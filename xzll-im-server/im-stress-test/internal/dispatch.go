package internal

import (
	"context"
	"time"
)

// 发压调度器（07 §6 开放负载模型）：按时间计划的固定到达速率派发；
// 双层在途闸（每连接 + 全局）非阻塞获取——发不出的记 not_started，不等待、不补发；
// offered rate（scheduled）不因上游变慢而降低（R05-3：限流不改变 offered rate）。
// 派发迟到超过容限（默认 100ms，对齐调度延迟 SLO）不再补发，如实记 not_started[late_dispatch]，
// 避免同步写阻塞后把过期计划瞬间补发成突刺。睡眠可被 ctx 取消。

// DefaultLateTolerance 派发迟到容限：超过即放弃该条（记 late_dispatch），不补发。
const DefaultLateTolerance = 100 * time.Millisecond

type DispatcherConfig struct {
	Plan              []PlannedSend
	StartTime         time.Time // runner 的阶段起点；独立调用留空时由 Run 建立
	PerConnInflight   int       // 单聊默认 32；群固定 1
	GlobalInflightMax int       // min(32768, 32×发送者数)，由场景层计算
	AckTimeout        time.Duration
	ContentSize       int
	RunID             string
	GroupID           int64         // >0 = 群模式（type=7 单在途 + 退役跳过）；单群兼容
	GroupSenderGroup  []int64       // T3 多群：senderIdx → groupId（非空时优先于 GroupID）
	C2CPeers          []int64       // 单聊：senderIdx → 对端 uid
	LateTolerance     time.Duration // 0 = DefaultLateTolerance
	TestDispatchDelay time.Duration // 仅测试：人为拖慢单次派发，制造迟到
}

// groupIDFor senderIdx → 群 ID（多群优先；单群回退 GroupID）。
func (d *DispatcherConfig) groupIDFor(senderIdx int) int64 {
	if senderIdx < len(d.GroupSenderGroup) {
		return d.GroupSenderGroup[senderIdx]
	}
	return d.GroupID
}

type connSlot struct {
	conn *WSClient
	sem  chan struct{}
}

type Dispatcher struct {
	cfg       DispatcherConfig
	sink      *Collector
	slots     []*connSlot
	globalSem chan struct{}
}

func NewDispatcher(cfg DispatcherConfig, sink *Collector, conns []*WSClient) *Dispatcher {
	perConn := cfg.PerConnInflight
	if perConn <= 0 {
		if cfg.GroupID > 0 || len(cfg.GroupSenderGroup) > 0 {
			perConn = 1 // 群：每发送连接最多 1 条在途（07 §6）
		} else {
			perConn = 32
		}
	}
	global := cfg.GlobalInflightMax
	if global <= 0 {
		global = 32768
	}
	tol := cfg.LateTolerance
	if tol <= 0 {
		tol = DefaultLateTolerance
	}
	cfg.LateTolerance = tol
	d := &Dispatcher{cfg: cfg, sink: sink, globalSem: make(chan struct{}, global)}
	for _, c := range conns {
		d.slots = append(d.slots, &connSlot{conn: c, sem: make(chan struct{}, perConn)})
	}
	return d
}

// Run 顺序执行计划：到点派发；ctx 取消立即停止（含计划等待期），全部派发完返回 nil。
func (d *Dispatcher) Run(ctx context.Context) error {
	if len(d.cfg.Plan) == 0 {
		return nil
	}
	start := d.cfg.StartTime
	if start.IsZero() {
		start = time.Now()
	}
	for _, p := range d.cfg.Plan {
		planned := start.Add(time.Duration(p.OffsetMs) * time.Millisecond)
		if wait := time.Until(planned); wait > 0 {
			timer := time.NewTimer(wait)
			select {
			case <-timer.C:
			case <-ctx.Done():
				timer.Stop()
				return ctx.Err()
			}
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		default:
		}
		d.dispatchOne(ctx, p, planned)
	}
	return ctx.Err()
}

func (d *Dispatcher) notStarted(logical, reason string, planned time.Time) {
	d.sink.Emit(Event{T: EvNotStarted, TS: planned.UnixMilli(), Logical: logical, Reason: reason})
	ProfileNotStarted.WithLabelValues(reason).Inc() // B 批：低基数 profile 计数
}

func (d *Dispatcher) dispatchOne(ctx context.Context, p PlannedSend, planned time.Time) {
	logical := LogicalID(d.cfg.RunID, p.SenderIdx, p.Seq)
	d.sink.Emit(Event{T: EvSched, TS: planned.UnixMilli(), Logical: logical}) // offered rate 恒定
	ProfileScheduled.Inc() // B 批

	// 迟到超过容限：不补发（避免阻塞恢复后突刺），如实记未发起
	if late := time.Since(planned); late > d.cfg.LateTolerance {
		d.notStarted(logical, "late_dispatch", planned)
		return
	}
	if d.cfg.TestDispatchDelay > 0 {
		timer := time.NewTimer(d.cfg.TestDispatchDelay)
		defer timer.Stop()
		select {
		case <-timer.C:
		case <-ctx.Done():
			d.notStarted(logical, "canceled", planned)
			return
		}
	}
	if p.SenderIdx >= len(d.slots) {
		d.notStarted(logical, "no_sender", planned)
		return
	}
	slot := d.slots[p.SenderIdx]
	groupMode := d.cfg.GroupID > 0 || len(d.cfg.GroupSenderGroup) > 0
	if groupMode && slot.conn.GroupRetired() {
		d.notStarted(logical, "sender_retired", planned)
		return
	}
	select {
	case <-slot.conn.Done():
		d.notStarted(logical, "conn_closed", planned)
		return
	default:
	}
	// 全局在途闸
	select {
	case d.globalSem <- struct{}{}:
	default:
		d.notStarted(logical, "global_inflight_full", planned)
		return
	}
	// 每连接在途闸
	select {
	case slot.sem <- struct{}{}:
	default:
		<-d.globalSem
		d.notStarted(logical, "inflight_full", planned)
		return
	}
	release := func() {
		<-slot.sem
		<-d.globalSem
	}

	content, err := BuildContent(d.cfg.RunID, p.SenderIdx, p.Seq, d.cfg.ContentSize)
	if err != nil {
		release()
		d.notStarted(logical, "content_error", planned)
		return
	}
	if groupMode {
		slot.conn.SendGroupAsyncWithContext(ctx, d.cfg.groupIDFor(p.SenderIdx), content, logical, d.cfg.AckTimeout, func(GroupSendResult) { release() })
		return
	}
	if p.SenderIdx >= len(d.cfg.C2CPeers) {
		release()
		d.notStarted(logical, "no_peer", planned)
		return
	}
	slot.conn.SendC2CAsyncWithContext(ctx, d.cfg.C2CPeers[p.SenderIdx], content, logical, d.cfg.AckTimeout, func(C2CSendResult) { release() })
}
