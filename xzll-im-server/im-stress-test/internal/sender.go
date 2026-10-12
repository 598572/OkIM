package internal

import (
	"context"
	"strings"
	"time"
)

// 发送状态机：C2C 按 clientMsgId 关联的异步发送 + 群 type=7 单在途（07 §6 / 09 §3）。
// 终态唯一：resolved CAS 保证一条等待只完成一次；迟到响应只计 stray。
// 等待项与定时器在锁内注册，关闭等待全部终态回调返回后才完成清理。
// onDone 应快速返回，不在回调内同步调用 Close（Close 会等待回调结束）。
// 事件语义（R04-6/R05-3）：EvStart=发起写出尝试（写前）；EvWire=写出成功（写后，含帧字节）；
// 写失败=已发起未写出（终态 write_fail），不得伪装 not_started。

// C2CSendResult 单聊异步发送终态。
type C2CSendResult struct {
	Logical     string
	Outcome     string // confirmed / unknown / timeout / write_fail / conn_closed
	Code        int32
	ServerMsgID uint64
}

// GroupSendResult 群发送终态。
type GroupSendResult struct {
	Logical string
	Outcome string // confirmed / rejected / unknown / timeout / write_fail / conn_closed / retired / busy
	Code    int32
}

// SendC2CAsync 发送单聊（内容自带标识），终态经 onDone 回调恰一次。
func (c *WSClient) SendC2CAsync(toUID int64, content, logical string, timeout time.Duration, onDone func(C2CSendResult)) {
	c.SendC2CAsyncWithContext(context.Background(), toUID, content, logical, timeout, onDone)
}

// SendC2CAsyncWithContext 入队即返回：EvStart=发起（入队前），EvWire 由每连接唯一
// writer goroutine 在真实写出后补发（ch08 批 E G2）。写出失败（含队列满）由 writer/
// 入队路径恰一次解析在途并释放调度闸。调度器线程永不触碰 socket。
func (c *WSClient) SendC2CAsyncWithContext(ctx context.Context, toUID int64, content, logical string, timeout time.Duration, onDone func(C2CSendResult)) {
	frame, _, key, err := BuildC2CSendFrame(c.userID, toUID, content)
	if err != nil {
		onDone(C2CSendResult{Logical: logical, Outcome: "write_fail"})
		return
	}
	// G2 契约：取消粒度=派发计划（dispatcher 阻断新发送）；写中断=Close。
	// 不给单条发送挂 AfterFunc——steady_end 计划性取消若关闭连接，会把在途
	// ServerAck/推送全部 RST（ch08 批 E E1 实测：已确认消息被补 wfail、2 条丢失假象）。
	entry := &pendingEntry{logical: logical, startedAt: time.Now(), done: func(res AckResult) {
		out := C2CSendResult{Logical: logical, Code: res.Code, ServerMsgID: res.MsgId}
		switch {
		case res.Err == "":
			out.Outcome = "confirmed"
		case res.Err == "server ack timeout":
			out.Outcome = "timeout"
		case strings.HasPrefix(res.Err, "ack unknown"):
			out.Outcome = "unknown"
		case res.Err == "write failed" || res.Err == "send outbox full":
			out.Outcome = "write_fail"
		default:
			out.Outcome = "conn_closed"
		}
		onDone(out)
	}}
	// R2-4：定时器创建+武装+公布在 pendingMu 内完成——不存在"ACK 先到但定时器
	// 尚未武装"的窗口（旧顺序在写阻塞期间 ACK 解析后，仍会武装一个活到超时的定时器）。
	c.waitMu.Lock()
	if c.closing.Load() {
		c.waitMu.Unlock()
		if logical != "" && c.sinkv() != nil {
			c.sinkv().Emit(Event{T: EvStart, TS: nowMs(), Logical: logical, Sender: uint64(c.userID), Recipient: uint64(toUID), Kind: "c2c", ClientMsgID: key})
			c.sinkv().Emit(Event{T: EvWriteFail, TS: nowMs(), Logical: logical, Reason: "write_fail", ClientMsgID: key})
		}
		onDone(C2CSendResult{Logical: logical, Outcome: "write_fail"})
		return
	}
	c.pendingMu.Lock()
	if _, exists := c.pending[key]; exists {
		c.pendingMu.Unlock()
		c.waitMu.Unlock()
		onDone(C2CSendResult{Logical: logical, Outcome: "write_fail"})
		return
	}
	c.pending[key] = entry
	c.waitWG.Add(1)
	c.liveWaitTimers.Add(1)
	entry.timer.Store(time.AfterFunc(timeout, func() {
		c.resolveEntry(entry, key, AckResult{Err: "server ack timeout"}, Event{T: EvTimeout})
	}))
	c.pendingMu.Unlock()
	c.waitMu.Unlock()

	if logical != "" && c.sinkv() != nil {
		c.sinkv().Emit(Event{T: EvStart, TS: nowMs(), Logical: logical, Sender: uint64(c.userID),
			Recipient: uint64(toUID), Kind: "c2c", ClientMsgID: key}) // 发起（入队前）；B 批：完整 clientMsgId hex
		ProfileStarted.Inc()
	}
	f := outFrame{data: frame, kind: ofC2CSend, logical: logical, clientMsgID: key,
		frameBytes: len(frame), entry: entry, key: key}
	if !c.enqueueOutbox(f) {
		// 队列满=连接积压；连接已关=写必失败：均按写失败收口（EvStart 已发，事实链完整）
		errMsg, evReason := "send outbox full", "outbox_full"
		if c.closing.Load() {
			errMsg, evReason = "write failed", "write_fail"
		}
		c.resolveEntry(entry, key, AckResult{Err: errMsg},
			Event{T: EvWriteFail, TS: nowMs(), Logical: logical, Reason: evReason, ClientMsgID: key})
		return
	}
}

// SendGroupAsync 群发送：每发送连接同一时刻最多 1 条在途；
// 超时 / 受理 UNKNOWN / 写失败 → 退役该连接（本轮不再在其上发新群消息）。
func (c *WSClient) SendGroupAsync(groupID int64, content, logical string, timeout time.Duration, onDone func(GroupSendResult)) {
	c.SendGroupAsyncWithContext(context.Background(), groupID, content, logical, timeout, onDone)
}

func (c *WSClient) SendGroupAsyncWithContext(ctx context.Context, groupID int64, content, logical string, timeout time.Duration, onDone func(GroupSendResult)) {
	if c.GroupRetired() {
		onDone(GroupSendResult{Logical: logical, Outcome: "retired"})
		return
	}
	frame, err := BuildGroupFrame(c.userID, groupID, content)
	if err != nil {
		onDone(GroupSendResult{Logical: logical, Outcome: "write_fail"})
		return
	}
	// G2：同 C2C——取消粒度=派发计划，不在发送上挂连接级 AfterFunc。
	gw := &groupWait{logical: logical, startedAt: time.Now(), done: onDone}
	c.waitMu.Lock()
	if c.closing.Load() {
		c.waitMu.Unlock()
		onDone(GroupSendResult{Logical: logical, Outcome: "conn_closed"})
		return
	}
	c.groupMu.Lock()
	if c.groupWait != nil {
		c.groupMu.Unlock()
		c.waitMu.Unlock()
		onDone(GroupSendResult{Logical: logical, Outcome: "busy"})
		return
	}
	c.groupWait = gw
	c.waitWG.Add(1)
	c.liveWaitTimers.Add(1)
	// R2-4：群等待定时器在锁内创建+武装+公布（无响应先到窗口）。
	gw.timer.Store(time.AfterFunc(timeout, func() {
		c.finishGroupWait(gw, GroupSendResult{Logical: logical, Outcome: "timeout"}, true, Event{T: EvTimeout})
	}))
	c.groupMu.Unlock()
	c.waitMu.Unlock()

	if logical != "" && c.sinkv() != nil {
		// 群 type=7 无 message ID（协议如此）：cmid 留空=未关联，不虚构
		c.sinkv().Emit(Event{T: EvStart, TS: nowMs(), Logical: logical, Sender: uint64(c.userID), Kind: "group"})
		ProfileStarted.Inc()
	}
	// ch08 批 E（G2）：入队即返回，写出/失败收口由 writer goroutine 恰一次完成
	if !c.enqueueOutbox(outFrame{data: frame, kind: ofGroupSend, logical: logical,
		frameBytes: len(frame), gw: gw}) {
		c.finishGroupWait(gw, GroupSendResult{Logical: logical, Outcome: "write_fail"}, true,
			Event{T: EvWriteFail, TS: nowMs(), Logical: logical, Reason: "outbox_full"})
	}
}

// GroupRetired 该连接是否已退役。
func (c *WSClient) GroupRetired() bool {
	c.groupMu.Lock()
	defer c.groupMu.Unlock()
	return c.groupRetiredFlg
}

// finishGroupWait 完成群等待槽（CAS 恰一次）。gw 为 nil 时作用于当前槽（连接关闭路径）。
// retire=true 时同时退役发送连接（结构性保护：type=7 无法关联，不让迟到响应错配下一条）。
func (c *WSClient) finishGroupWait(gw *groupWait, res GroupSendResult, retire bool, ev Event) {
	c.groupMu.Lock()
	if gw == nil {
		gw = c.groupWait
	}
	if gw == nil || c.groupWait != gw || !gw.resolved.CompareAndSwap(false, true) {
		c.groupMu.Unlock()
		return
	}
	c.groupWait = nil
	if retire {
		c.groupRetiredFlg = true
	}
	c.groupMu.Unlock()
	if t := gw.timer.Load(); t != nil {
		t.Stop()
	}
	defer c.waitWG.Done()
	defer markWaitTimerStopped(&gw.timerStopped, &c.liveWaitTimers)
	if c.sinkv() != nil && ev.T != "" {
		ev.Logical = gw.logical
		if ev.TS == 0 {
			ev.TS = nowMs()
		}
		ev.LatencyMs = float64(time.Since(gw.startedAt).Milliseconds())
		c.sinkv().Emit(ev)
		// B 批必修 1：群确认/超时也进 profile 计数与确认延迟直方图
		//（延迟采样自真实 gw.startedAt；群 type=7 无 message ID，不虚构 cmid）
		switch ev.T {
		case EvConfirm:
			ProfileConfirms.Inc()
			ProfileConfirmLatencyMs.Observe(ev.LatencyMs)
			AckLatencyMs.Observe(ev.LatencyMs)
		case EvTimeout:
			ProfileConfirmTimeouts.Inc()
		}
	}
	gw.done(res)
}

// handleGroupSendResp 处理 type=7 响应：有等待槽按 code 分类终态；无槽（含退役后迟到）只计 stray。
func (c *WSClient) handleGroupSendResp(cls *Classified) {
	var res GroupSendResult
	var ev Event
	retire := false
	switch cls.Class {
	case ClassGroupSendOK:
		res.Outcome = "confirmed"
		ev.T = EvConfirm
	case ClassGroupSendReject:
		res.Outcome = "rejected"
		res.Code = cls.Code
		ev.T = EvReject
		ev.Code = cls.Code
	default:
		res.Outcome = "unknown"
		res.Code = cls.Code
		ev.T = EvUnknown
		ev.Code = cls.Code
		retire = true // 受理 UNKNOWN：无法断言未入 MQ，退役防错配（07 §6）
	}
	c.groupMu.Lock()
	gw := c.groupWait
	c.groupMu.Unlock()
	if gw == nil {
		ProtocolErrors.WithLabelValues("group_resp_stray").Inc()
		if c.sinkv() != nil {
			c.sinkv().Emit(Event{T: EvStrayResp, TS: nowMs(), Code: cls.Code})
		}
		return
	}
	res.Logical = gw.logical
	c.finishGroupWait(gw, res, retire, ev)
}
