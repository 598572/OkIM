package internal

import (
	"bufio"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// Event 事件分片的统一记录（NDJSON 一行一条）。
// 对账、分位数、outcome 全部由回放事件重算（08 §5.1：报告汇总器从事件重算，不依赖在线计数）。
type Event struct {
	Seq         int64   `json:"seq"`
	T           string  `json:"t"`
	TS          int64   `json:"ts"`
	Logical     string  `json:"lid,omitempty"` // 逻辑消息 runId:senderIdx:senderSeq
	ClientMsgID string  `json:"cmid,omitempty"` // B 批：完整 16 字节 clientMsgId 的稳定 hex（空=该事件协议无此 ID/未关联）
	Sender      uint64  `json:"snd,omitempty"`
	Recipient   uint64  `json:"rcp,omitempty"`
	Kind        string  `json:"k,omitempty"` // c2c / group
	Code        int32   `json:"code,omitempty"`
	MsgID       uint64  `json:"mid,omitempty"`
	ServerMsgID uint64  `json:"smid,omitempty"`
	FrameBytes  int     `json:"fb,omitempty"`
	LatencyMs   float64 `json:"lat,omitempty"`
	Reason      string  `json:"rsn,omitempty"`
	Dup         bool    `json:"dup,omitempty"`
	Echo        bool    `json:"echo,omitempty"`
	Conn        string  `json:"conn,omitempty"`
	Detail      string  `json:"d,omitempty"`
}

// 事件类型常量（T 字段）
const (
	EvSched         = "sched"  // 计划到点（TS=计划时刻）
	EvStart         = "start"  // 发起发送（写出尝试前；TS=实际发起）
	EvWire          = "wire"   // 写出成功（R04-6：与 start 分离，TS=写出完成，含帧字节数）
	EvNotStarted    = "nstart" // 计划到点但未发起（Reason 见 dispatch/sender）
	EvConfirm       = "conf"   // 发送确认（c2c 三条件 / group type=7 code=1）
	EvUnknown       = "unk"    // 受理 UNKNOWN（保留 code）
	EvReject        = "rej"    // 群明确拒绝 code=-1/-5
	EvTimeout       = "tmo"    // 确认等待超时
	EvWriteFail     = "wfail"  // 已发起但写出失败（R04-6：独立于 not_started 与 timeout）
	EvDeliveryRcpt  = "drcp"   // 发送方收到 status=3 送达回执
	EvPush          = "push"   // 接收侧收到推送（Dup/Echo/Kind/Recipient）
	EvDeliveryAck   = "dack"   // 我方回出的送达 ACK
	EvConn          = "conn"   // 连接事件（Detail: login_ok/login_fail/handshake_ok/closed_abnormal/closed_normal）
	EvUnmatchedAck  = "unmatch"// 未知 clientMsgId 的 ACK
	EvStrayResp     = "stray"  // 退役/无等待时到达的 type=7 响应
	EvIllegalPush   = "ill"    // code!=1 的推送
	EvProtocolError = "perr"   // 解码失败
	EvPhase         = "phase"  // 阶段边界（Detail=ramp_end/load_start/steady_start/steady_end/drain_end）
	EvDedupOverflow = "dover"  // 在线去重缓存溢出（精确重复改由回放计算）
	EvReadReceiptSent = "rsent" // T1：我方发出的已读回执（Sender=self，Recipient=对端/群，ServerMsgID=水位线 msgId）
	EvReadReceiptPush = "rrcp"  // T1：收到的已读回执推送 type=15（Sender=标记已读者，ServerMsgID=其水位线）
)

// EventLogOptions 测试可调参数。
type EventLogOptions struct {
	ChanSize   int // 有界缓冲（默认 65536）
	ShardLines int // 每分片行数（默认 100000）
}

// shardWriter 分片写出（注入面：测试可替换以模拟 IO 失败，R03-2）。
type shardWriter interface {
	Write(p []byte) (int, error)
	Flush() error
	Close() error
}

type fileShard struct {
	f *os.File
	w *bufio.Writer
}

func (s *fileShard) Write(p []byte) (int, error) { return s.w.Write(p) }
func (s *fileShard) Flush() error                { return s.w.Flush() }
func (s *fileShard) Close() error {
	if err := s.w.Flush(); err != nil {
		s.f.Close()
		return err
	}
	return s.f.Close()
}

// EventLog 分片 NDJSON 事件日志：有界 channel + 单后台写 goroutine + 溢出计数。
// 不变量（R03）：
//   - 每条 Emit 尝试要么入队落盘、要么计入 Dropped（关闭后/缓冲满/写失败），绝不静默消失；
//   - 并发 Emit/Close 安全（emitMu 读写锁统一关闭与投递边界，无 send-on-closed）；
//   - Seq 全局唯一（Add 返回值直接赋值，不二次 Load）；
//   - 首个 IO 错误保留并传播到 Healthy()/Close()，Dropped==0 且 Close==nil ⇒ 全部落盘。
// ch08 批 E（G3）：写循环每轮批量排空（≤256 条）+ marshal/write 阶段耗时计数
//（/live 观测），单写者顺序不变——落盘顺序仍与 Seq 一致。
type EventLog struct {
	dir        string
	ch         chan Event
	wg         sync.WaitGroup
	seq        atomic.Int64
	dropped    atomic.Int64
	paused     atomic.Bool // 测试钩子：暂停消费制造溢出
	closedFlag atomic.Bool
	closeMu    sync.Mutex   // Close 串行化
	emitMu     sync.RWMutex // Emit(读) 与 Close 关闭 channel(写) 互斥（R03-1）
	shardLines int

	marshalNanos atomic.Int64
	writeNanos   atomic.Int64

	ioErrMu  sync.Mutex
	firstIOErr error

	openShard func(path string) (shardWriter, error) // 注入面（nil=默认 os.Create）
}

func NewEventLog(dir string, opts EventLogOptions) (*EventLog, error) {
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, err
	}
	if opts.ChanSize <= 0 {
		// ch08 v16：65536→524288——发压器在 steady_end 取消/排空瞬间有 3-10 万级事件突发
		//（timeout/wfail 一次性核销），65K 缓冲被打穿计入 dropped=INCONCLUSIVE。
		// 512K ≈ 80-100MB 内存，102 7.6G 可承受。
		opts.ChanSize = 524288
	}
	if opts.ShardLines <= 0 {
		opts.ShardLines = 100000
	}
	el := &EventLog{dir: dir, ch: make(chan Event, opts.ChanSize), shardLines: opts.ShardLines}
	el.wg.Add(1)
	go el.writeLoop()
	return el, nil
}

// Emit 非阻塞投递；关闭后/缓冲满计入 Dropped（证据不完整信号，绝不静默）。
func (el *EventLog) Emit(ev Event) {
	el.emitMu.RLock()
	if el.closedFlag.Load() {
		el.emitMu.RUnlock()
		el.dropped.Add(1)
		return
	}
	ev.Seq = el.seq.Add(1) // Add 返回值直接使用（R03-3：不二次 Load 防重复）
	select {
	case el.ch <- ev:
		el.emitMu.RUnlock()
	default:
		el.emitMu.RUnlock()
		el.dropped.Add(1)
	}
}

func (el *EventLog) Dropped() int64 { return el.dropped.Load() }
func (el *EventLog) Dir() string    { return el.dir }

// ChanDepth 当前事件缓冲深度（/live 观测；近似值，仅反映采样瞬间）。
func (el *EventLog) ChanDepth() int {
	if el == nil {
		return 0
	}
	return len(el.ch)
}

// StageNanos 阶段耗时累计（marshal/write，纳秒；/live 观测写循环健康度）。
func (el *EventLog) StageNanos() (marshalNs, writeNs int64) {
	return el.marshalNanos.Load(), el.writeNanos.Load()
}

func (el *EventLog) recordIOError(err error) {
	if err == nil {
		return
	}
	el.ioErrMu.Lock()
	if el.firstIOErr == nil {
		el.firstIOErr = err
	}
	el.ioErrMu.Unlock()
}

// Healthy 是否仍可承担可靠性证据（无 IO 失败；溢出另查 Dropped）。
func (el *EventLog) Healthy() bool {
	el.ioErrMu.Lock()
	defer el.ioErrMu.Unlock()
	return el.firstIOErr == nil
}

func (el *EventLog) ioError() error {
	el.ioErrMu.Lock()
	defer el.ioErrMu.Unlock()
	return el.firstIOErr
}

func (el *EventLog) openShardFile(path string) (shardWriter, error) {
	if el.openShard != nil {
		return el.openShard(path)
	}
	f, err := os.Create(path)
	if err != nil {
		return nil, err
	}
	return &fileShard{f: f, w: bufio.NewWriterSize(f, 1<<23)}, nil
}

func (el *EventLog) writeLoop() {
	defer el.wg.Done()
	shardIdx := 0
	lines := 0
	var w shardWriter
	newShard := func() {
		if w != nil {
			if err := w.Close(); err != nil {
				el.recordIOError(err)
			}
			w = nil
		}
		path := filepath.Join(el.dir, fmt.Sprintf("events-%d.jsonl", shardIdx))
		sw, err := el.openShardFile(path)
		if err != nil {
			el.recordIOError(err) // 打不开分片：事件转入溢出计数，不写旧文件（R03-2）
			return
		}
		w = sw
		shardIdx++
		lines = 0
	}
	// writeEv 单条落盘（含分片轮转）；false=分片不可用，事件只能入溢出计数。
	writeEv := func(ev Event) bool {
		if lines >= el.shardLines || w == nil {
			newShard()
			if w == nil {
				el.dropped.Add(1)
				return false
			}
		}
		t0 := time.Now()
		data, err := json.Marshal(ev)
		el.marshalNanos.Add(time.Since(t0).Nanoseconds())
		if err != nil {
			el.dropped.Add(1)
			return true
		}
		t1 := time.Now()
		_, werr := w.Write(append(data, '\n'))
		el.writeNanos.Add(time.Since(t1).Nanoseconds())
		if werr != nil {
			el.recordIOError(werr)
			el.dropped.Add(1)
			return true
		}
		lines++
		return true
	}
	flushTicker := time.NewTicker(100 * time.Millisecond) // 周期 flush：空转时也及时暴露 IO 错误（R03-2）
	defer flushTicker.Stop()
	for {
		select {
		case ev, ok := <-el.ch:
			if !ok {
				if w != nil {
					if err := w.Close(); err != nil {
						el.recordIOError(err)
					}
				}
				return
			}
			if el.paused.Load() {
				// 测试钩子：暂停期间事件滞留 channel；Close 会解除暂停并排空
				for el.paused.Load() {
					time.Sleep(time.Millisecond)
				}
			}
			if !writeEv(ev) {
				continue
			}
			// ch08 批 E（G3）：批量排空——高吞吐时摊薄 select/调度开销（顺序不变）。
			// v16：255→4096，与 512K 缓冲配套，尾部突发单轮排空能力提升 16 倍。
			drain:
				for i := 0; i < 4096; i++ {
				if el.paused.Load() {
					break drain
				}
				select {
				case ev2, ok2 := <-el.ch:
					if !ok2 {
						if w != nil {
							if err := w.Close(); err != nil {
								el.recordIOError(err)
							}
						}
						return
					}
					if !writeEv(ev2) {
						break drain
					}
				default:
					break drain
				}
			}
		case <-flushTicker.C:
			if w != nil {
				if err := w.Flush(); err != nil {
					el.recordIOError(err)
				}
			}
		}
	}
}

// Pause 仅测试用：暂停后台消费以制造缓冲溢出。
func (el *EventLog) Pause() { el.paused.Store(true) }

// Close 幂等：停写入、排空缓冲、flush 全部分片；返回首个 IO 错误（R03-2）。
func (el *EventLog) Close() error {
	el.closeMu.Lock()
	defer el.closeMu.Unlock()
	if el.closedFlag.Load() {
		return el.ioError()
	}
	// 取写锁后置位+关闭：与 Emit 的读锁互斥，杜绝 send-on-closed（R03-1）
	el.emitMu.Lock()
	el.closedFlag.Store(true)
	close(el.ch)
	el.emitMu.Unlock()
	el.paused.Store(false)
	el.wg.Wait()
	return el.ioError()
}

// shardIndex 从文件名提取数字序（events-10000.jsonl → 10000）。
func shardIndex(name string) (int64, bool) {
	if !strings.HasPrefix(name, "events-") || !strings.HasSuffix(name, ".jsonl") {
		return 0, false
	}
	n, err := strconv.ParseInt(strings.TrimSuffix(strings.TrimPrefix(name, "events-"), ".jsonl"), 10, 64)
	if err != nil || n < 0 {
		return 0, false
	}
	return n, true
}

// ReplayEvents 按分片数字序回放全部事件（离线归并入口，R03-4）。
func ReplayEvents(dir string, fn func(Event) error) error {
	ents, err := os.ReadDir(dir)
	if err != nil {
		return err
	}
	type shard struct {
		name string
		idx  int64
	}
	shards := []shard{}
	for _, e := range ents {
		if e.IsDir() {
			continue
		}
		if idx, ok := shardIndex(e.Name()); ok {
			shards = append(shards, shard{name: e.Name(), idx: idx})
		}
	}
	sort.Slice(shards, func(i, j int) bool { return shards[i].idx < shards[j].idx })
	for _, s := range shards {
		f, err := os.Open(filepath.Join(dir, s.name))
		if err != nil {
			return err
		}
		sc := bufio.NewScanner(f)
		sc.Buffer(make([]byte, 0, 64*1024), 1<<20)
		for sc.Scan() {
			line := strings.TrimSpace(sc.Text())
			if line == "" {
				continue
			}
			var ev Event
			if err := json.Unmarshal([]byte(line), &ev); err != nil {
				f.Close()
				return fmt.Errorf("事件行损坏 %s: %w", s.name, err)
			}
			if err := fn(ev); err != nil {
				f.Close()
				return err
			}
		}
		if err := sc.Err(); err != nil {
			f.Close()
			return err
		}
		f.Close()
	}
	return nil
}
