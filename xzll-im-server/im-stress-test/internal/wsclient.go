package internal

import (
	"context"
	"fmt"
	"net"
	"net/http"
	"strconv"
	"sync"
	"sync/atomic"
	"time"

	pb "im-stress-test/internal/proto"

	"github.com/gorilla/websocket"
)

// writeDeadline 单次业务帧写出的硬期限（R05-3：网络写必须有界，防同步写卡死调度）。
const writeDeadline = 5 * time.Second

// outboxCap 每连接出站队列容量：发送/回执帧只入队，由独立 writer goroutine 串行写出。
// 队列满=该连接严重积压，按写失败处理（计入对应计数，不阻塞读循环与调度器）。
const outboxCap = 128

// 出站帧种类：沿用 MessagesSent 历史 label（c2c/group）保持指标连续；
// send 与 ack 的区分由 entry/gw/ackEvent 是否为空决定，不靠 kind。
const (
	ofC2CSend  = "c2c"
	ofGroupSend = "group"
	ofC2CAck   = "c2c"
	ofGroupAck = "group"
	ofReadReceipt = "read" // T1：已读回执（writer 走 rsent 事件路径）
)

// outFrame 出站帧：writer goroutine 的写出单元。sends 携带在途表项（写出失败需
// 解析等待并释放调度闸）；acks 携带成功后补发的事件。单一 FIFO 保证每连接帧序。
type outFrame struct {
	data        []byte
	kind        string
	logical     string
	clientMsgID string
	frameBytes  int
	entry       *pendingEntry // c2c/group send：写出失败时恰一次解析
	key         string        // entry 的 pending 键
	gw          *groupWait    // group send：写出失败时退役
	ackEvent    *Event        // ack：写出成功后补发（TS 由 writer 按实际写出时刻回填）
}

// WSClient 模拟单个客户端连接（真实登录契约版 + 压测状态机版）：
// - 握手 header 带 token + uid（token 来自 /im-auth/oauth/token 真实登录）；
// - 心跳：25s WS Ping 控制帧；
// - 发送确认按分类三条件（code=1∧status=1∧ID 匹配）；status=3 送达回执只计事件不消费等待；
// - 群发送 type=7 单在途；超时/UNKNOWN/写失败退役；迟到响应只计 stray；
// - 收到合法推送（C2C/群，含回显、含重复）一律回送达 ACK；重复推送再 ACK 并计原始重复。
// 生命周期（R05-2）：shutdownOnce 保证 done 关闭/conn.Close/在线计数递减各恰一次；
// 对端异常断开与本地 Close 都走同一收口；Close 幂等且并发安全。
type WSClient struct {
	conn   *websocket.Conn
	userID int64
	target string
	done   chan struct{}
	wg     sync.WaitGroup
	onMsg  func(msgType pb.MsgType, payload []byte, latencyMs float64)
	// sink 压测路径注入；冒烟路径为 nil 保持原行为。
	// read loop 在构造时即启动，注入必须与读取无竞态（atomic.Pointer）。
	sinkPtr atomic.Pointer[Collector]

	// ch08 批 E（G2）：每连接出站队列 + 单一 writer goroutine。
	// 读循环与调度器只入队，永不在自己栈上做同步 socket 写——
	// 否则一条连接的 TCP 背压会同时卡死读循环（ACK 延迟暴增）与调度节拍（级联 late_dispatch）。
	outbox    chan outFrame
	outboxCap int

	// C2C 在途表：clientMsgId hex → 等待项
	pendingMu sync.Mutex
	pending   map[string]*pendingEntry

	// 群发送单在途等待槽（type=7 响应无关联字段，只能按连接单在途）
	groupMu         sync.Mutex
	groupWait       *groupWait
	groupRetiredFlg bool

	// R2-4：在途等待定时器计数（武装 +1、恰一次停止 -1）。
	// 清理证明不再仅凭 pending 表为空——已解析出表的定时器及终态回调也必须结束。
	liveWaitTimers atomic.Int64
	waitMu         sync.Mutex     // 关闭与等待项注册互斥，禁止 Wait 开始后新增等待项
	waitWG         sync.WaitGroup // 终态回调也属于清理范围，不能只等 timer.Stop

	// 生命周期收口（R05-2）
	shutdownOnce  sync.Once
	closing       atomic.Bool // 本地主动关闭标记（区分正常/异常断开）
	abnormalClose atomic.Bool // R2-3：非本地主动断开（shutdown 时判定，连接统计用）

	createdAt time.Time // ch08 S5 诊断：连接建立时刻（异常关闭时记存活时长）

	lastPushMu    sync.Mutex
	lastPushMsgId uint64 // 冒烟路径（无 sink）的相邻重复检测

	// T1 已读回执：节流水位线模型（真实客户端=进会话批量已读，非逐条回执）。
	// SetReadPolicy 在 SetSink 之后、首个推送到达之前调用（接收循环启动前后均可，
	// 字段仅在 receiveLoop goroutine 读写，readMu 只保护 map 增长）。
	readEnabled   bool
	readRatioPct  int
	readThrottleN int
	readThrottle  time.Duration
	readSeq       uint64                // 确定性比例选择器：readSeq%100 < ratio 即标记
	readBufs      map[string]*readBuf_t // convKey -> 水位线缓冲
}

// readBuf_t 单会话已读水位线缓冲（convKey → 缓冲）。
type readBuf_t struct {
	lastMsgID uint64
	count     int
	lastSent  time.Time
}

type pendingEntry struct {
	logical      string
	startedAt    time.Time
	resolved     atomic.Bool
	wfailEmitted atomic.Bool // 恰一次 EvWriteFail 发射权（writer 写错 / ctx 取消竞争）
	timer        atomic.Pointer[time.Timer] // 锁内创建+武装+公布（R2-4）
	timerStopped atomic.Bool                // 恰一次停止标记（含解析先于武装路径）
	done         func(AckResult)
}

type groupWait struct {
	logical      string
	startedAt    time.Time
	resolved     atomic.Bool
	wfailEmitted atomic.Bool // 同 pendingEntry：恰一次 EvWriteFail
	timer        atomic.Pointer[time.Timer]
	timerStopped atomic.Bool
	done         func(GroupSendResult)
}

// markWaitTimerStopped 恰一次标记等待定时器已停止并递减在途计数（R2-4）。
func markWaitTimerStopped(stopped *atomic.Bool, live *atomic.Int64) {
	if stopped.CompareAndSwap(false, true) {
		live.Add(-1)
	}
}

// UnstoppedWaitTimers 尚未完成的等待定时器/回调数（含已解析出表项；清理证明用）。
func (c *WSClient) UnstoppedWaitTimers() int64 { return c.liveWaitTimers.Load() }

// newWSClientWithConn 测试构造：注入已包装的连接，启动接收与写出循环。
// 在线计数与正式构造对齐（Close 会递减）。
func newWSClientWithConn(wconn *websocket.Conn, userID int64) *WSClient {
	c := &WSClient{conn: wconn, userID: userID, done: make(chan struct{}),
		pending: make(map[string]*pendingEntry), outbox: make(chan outFrame, outboxCap), outboxCap: outboxCap}
	ConnectionsActive.Inc()
	c.wg.Add(2)
	go c.receiveLoop()
	go c.writeLoop()
	return c
}

// AckResult 服务端 ACK 等待结果
type AckResult struct {
	MsgId  uint64 // 服务端消息 ID（雪花）
	Err    string // 非空表示失败（超时/连接关闭/受理 UNKNOWN）
	Code   int32  // UNKNOWN 时保留原始响应 code
	WaitMs float64
}

// stressHandshakeTimeout WS 握手上界（R07-2：WS 操作不得无限等待）。
const stressHandshakeTimeout = 10 * time.Second

// ch08 十万连接：多源 IP 轮询绑定——单一 (源IP,目标元组) 受临时端口 ~64K 上限约束，
// 多源 IP 线性扩展连接容量。包级配置由入口按 profile 一次性注入（SetSourceIPs）。
var (
	sourceIPsMu    sync.Mutex
	sourceIPs      []string
	sourceIPsNext  uint64
)

// SetSourceIPs 注入源 IP 列表（空列表=不做绑定，走内核默认选路）。
func SetSourceIPs(ips []string) {
	sourceIPsMu.Lock()
	defer sourceIPsMu.Unlock()
	sourceIPs = ips
}

// nextSourceIP 轮询取一个源 IP；未配置返回 nil。
func nextSourceIP() net.IP {
	sourceIPsMu.Lock()
	defer sourceIPsMu.Unlock()
	if len(sourceIPs) == 0 {
		return nil
	}
	ip := net.ParseIP(sourceIPs[sourceIPsNext%uint64(len(sourceIPs))])
	sourceIPsNext++
	return ip
}

// NewWSClient 建立一个新的 WebSocket 连接（token 为登录所得 JWT，不落日志）
func NewWSClient(target string, userID int64, token string, onMsg func(pb.MsgType, []byte, float64)) (*WSClient, error) {
	return NewWSClientContext(context.Background(), target, userID, token, onMsg)
}

// dialWSCancellable 取消可打断的 WS 拨号（R2-6）。
// gorilla v1.5.3 在 TCP 已建连后的握手读不随 ctx 取消中断（SetDeadline 是建连时的
// 固定期限，只等 HandshakeTimeout）——这里经 NetDialContext 捕获底层 conn，
// ctx 结束即关闭它使握手读立即失败。内层拨号受握手上界约束、结果始终被回收
// （有管理的等待，不是无人看管的 goroutine）。
func dialWSCancellable(ctx context.Context, urlStr string, header map[string][]string) (*websocket.Conn, error) {
	var mu sync.Mutex
	var raw net.Conn
	d := &websocket.Dialer{
		HandshakeTimeout: stressHandshakeTimeout,
		NetDialContext: func(dctx context.Context, network, addr string) (net.Conn, error) {
			dialer := &net.Dialer{}
			if sip := nextSourceIP(); sip != nil {
				dialer.LocalAddr = &net.TCPAddr{IP: sip}
			}
			nc, err := dialer.DialContext(dctx, network, addr)
			if err == nil {
				mu.Lock()
				if ctx.Err() != nil {
					mu.Unlock()
					_ = nc.Close()
					return nil, ctx.Err()
				}
				raw = nc
				mu.Unlock()
			}
			return nc, err
		},
	}
	ch := make(chan dialResult, 1)
	go func() {
		nc, _, derr := d.DialContext(ctx, urlStr, http.Header(header))
		ch <- dialResult{nc, derr}
	}()
	closeRaw := func() {
		mu.Lock()
		if raw != nil {
			_ = raw.Close() // 关闭底层 conn → 阻塞中的握手读立即失败
		}
		mu.Unlock()
	}
	return settleDial(ctx, ch, closeRaw)
}

type dialResult struct {
	conn *websocket.Conn
	err  error
}

// settleDial 归并拨号结果与取消（并发成功/取消边界，R3）。
// 取消到达时无论内层是否恰好成功：关闭底层 conn，收口内层返回的连接，
// 返回取消错误——绝不把已关闭连接当成功交回（旧实现取消分支可交回已关 conn）。
// 内层拨号受握手上界约束、结果始终被回收（有管理的等待）。
func settleDial(ctx context.Context, ch <-chan dialResult, closeRaw func()) (*websocket.Conn, error) {
	select {
	case r := <-ch:
		return r.conn, r.err
	case <-ctx.Done():
		closeRaw()
		r := <-ch // 回收内层结果（有界：≤握手上界 10s）
		if r.conn != nil {
			_ = r.conn.Close()
		}
		return nil, ctx.Err()
	}
}

// NewWSClientContext 建 WebSocket 连接；ctx 取消/超时即中断拨号（含握手读，R2-6）。
func NewWSClientContext(ctx context.Context, target string, userID int64, token string, onMsg func(pb.MsgType, []byte, float64)) (*WSClient, error) {
	start := time.Now()

	url := fmt.Sprintf("ws://%s/websocket?userId=%d", target, userID)
	header := map[string][]string{
		"token": {token},
		"uid":   {strconv.FormatInt(userID, 10)},
	}

	conn, err := dialWSCancellable(ctx, url, header)
	if err != nil {
		ConnectionsFailed.WithLabelValues("dial").Inc()
		return nil, fmt.Errorf("dial failed: %w", err)
	}

	ConnectDurationMs.Observe(float64(time.Since(start).Milliseconds()))
	ConnectionsSuccess.Inc()
	ConnectionsActive.Inc()

	c := &WSClient{
		conn:      conn,
		createdAt: time.Now(),
		userID:    userID,
		target:    target,
		done:      make(chan struct{}),
		onMsg:     onMsg,
		pending:   make(map[string]*pendingEntry),
		outbox:    make(chan outFrame, outboxCap),
		outboxCap: outboxCap,
	}

	c.wg.Add(2)
	go c.receiveLoop()
	go c.writeLoop()

	return c, nil
}

// cmidHex clientMsgId 必须是完整 16 字节才记 hex；缺失/不合法 → 空串（未关联，明确不猜测）。
func cmidHex(id []byte) string {
	if len(id) == 16 {
		return fmt.Sprintf("%x", id)
	}
	return ""
}

// SetSink 注入事件收集器（压测路径；与运行中的接收循环无竞态）。
func (c *WSClient) SetSink(sink *Collector) { c.sinkPtr.Store(sink) }

// SetReadPolicy 启用已读回执（T1）：ratio∈[1,100] 百分比，throttleN 条或 throttle 时长
// 触发一次水位线回执（真实客户端批量已读语义）。ratio<=0 = 关闭（默认）。
func (c *WSClient) SetReadPolicy(ratio, throttleN int, throttle time.Duration) {
	if ratio <= 0 {
		return
	}
	if throttleN < 1 {
		throttleN = 1
	}
	if throttle <= 0 {
		throttle = time.Second
	}
	c.readEnabled = true
	c.readRatioPct = ratio
	c.readThrottleN = throttleN
	c.readThrottle = throttle
	c.readBufs = map[string]*readBuf_t{}
}

// maybeMarkRead 收到推送后的已读标记（确定性比例：readSeq%100 < ratio）；
// 满 throttleN 条或距上次回执 ≥throttle 即冲刷水位线。返回 true=本次触发了回执冲刷。
func (c *WSClient) maybeMarkRead(convKey string, chatType int32, to int64, msgID uint64) bool {
	if !c.readEnabled {
		return false
	}
	c.readSeq++
	if int(c.readSeq%100) >= c.readRatioPct {
		return false
	}
	buf := c.readBufs[convKey]
	if buf == nil {
		buf = &readBuf_t{lastSent: time.Now()}
		if c.readBufs == nil {
			c.readBufs = map[string]*readBuf_t{}
		}
		c.readBufs[convKey] = buf
	}
	if msgID > buf.lastMsgID {
		buf.lastMsgID = msgID // 水位线只升不降（与服务端 $max 语义一致）
	}
	buf.count++
	if buf.count < c.readThrottleN && time.Since(buf.lastSent) < c.readThrottle {
		return false
	}
	return c.flushReadBuf(convKey, buf, chatType, to)
}

// flushReadBuf 冲刷单会话水位线：构建 type=14 帧 + rsent 事件（写出成功后由 writer 补发）。
func (c *WSClient) flushReadBuf(convKey string, buf *readBuf_t, chatType int32, to int64) bool {
	if buf == nil || buf.count == 0 || buf.lastMsgID == 0 {
		return false
	}
	frame, err := BuildReadReceiptFrame(c.userID, to, int64(buf.lastMsgID), chatType)
	if err != nil {
		ProtocolErrors.WithLabelValues("build_read_receipt").Inc()
		return false
	}
	ev := Event{T: EvReadReceiptSent, Recipient: uint64(to),
		ServerMsgID: buf.lastMsgID, Sender: uint64(c.userID)}
	if chatType == ChatTypeGroup {
		ev.Kind = "group"
	} else {
		ev.Kind = "c2c"
	}
	ok := c.enqueueOutbox(outFrame{data: frame, kind: ofReadReceipt, ackEvent: &ev})
	buf.count = 0
	buf.lastSent = time.Now()
	return ok
}

// flushAllReadReceipts 心跳 tick 调用：冲刷所有会话未满批的水位线尾部。
func (c *WSClient) flushAllReadReceipts() {
	if !c.readEnabled {
		return
	}
	for key, buf := range c.readBufs {
		if buf.count > 0 && time.Since(buf.lastSent) >= c.readThrottle {
			var chatType int32 = ChatTypeC2C
			var to int64
			if key[0] == 'g' {
				chatType = ChatTypeGroup
			}
			if v, err := strconv.ParseInt(key[2:], 10, 64); err == nil {
				to = v
			}
			c.flushReadBuf(key, buf, chatType, to)
		}
	}
}

// sinkv 读取当前收集器（可能为 nil，Collector 方法均为 nil 安全）。
func (c *WSClient) sinkv() *Collector { return c.sinkPtr.Load() }

// UserID 返回客户端的 userId
func (c *WSClient) UserID() int64 { return c.userID }

// Done 返回连接关闭信号 channel（正常关闭与异常断开都会关闭，R05-2）
func (c *WSClient) Done() <-chan struct{} { return c.done }

// StartHeartbeat 启动心跳 goroutine（WS Ping 控制帧）。
// gorilla 契约：WriteControl 可与其他写并发——心跳不走出站队列，永不被数据帧背压拖住。
func (c *WSClient) StartHeartbeat(interval time.Duration) {
	c.wg.Add(1)
	go func() {
		defer c.wg.Done()
		ticker := time.NewTicker(interval)
		defer ticker.Stop()
		for {
			select {
			case <-ticker.C:
				c.flushAllReadReceipts() // T1：冲刷未满批的水位线尾部（25s 一次兜底）
				if err := c.conn.WriteControl(websocket.PingMessage, nil, time.Now().Add(5*time.Second)); err != nil {
					return
				}
			case <-c.done:
				return
			}
		}
	}()
}

// enqueueOutbox 非阻塞入队；false=连接已关闭或队列满（连接积压，调用方按写失败收口）。
func (c *WSClient) enqueueOutbox(f outFrame) bool {
	select {
	case <-c.done:
		return false // writer 已退出：入队只会悬空到超时，立即按写失败收口
	default:
	}
	select {
	case c.outbox <- f:
		return true
	default:
		return false
	}
}

// emitWriteFailOnce 恰一次补发 EvWriteFail（写出失败事实不随解析竞争丢失）。
func (c *WSClient) emitWriteFailOnce(marker *atomic.Bool, logical, cmid string) {
	if !marker.CompareAndSwap(false, true) {
		return
	}
	if s := c.sinkv(); s != nil {
		s.Emit(Event{T: EvWriteFail, TS: nowMs(), Logical: logical, Reason: "write_fail", ClientMsgID: cmid})
	}
}

// writeLoop 每连接唯一的数据帧写出者：单 FIFO 保证帧序，同步写只发生在这里。
// 任何一条帧的 TCP 背压最多拖慢本连接的写出，不再波及读循环（ACK 接收）与全局调度。
func (c *WSClient) writeLoop() {
	defer c.wg.Done()
	for {
		select {
		case f := <-c.outbox:
			c.writeOutbound(f)
		case <-c.done:
			c.drainOutboxOnClose()
			return
		}
	}
}

// drainOutboxOnClose 关闭时排空残留出站帧：已入队未写出的发送按 conn_closed 恰一次
// 收口（旧同步写「闸门等待中被取消」的等价语义）并补 EvWriteFail；ack 帧直接丢弃。
// 与 failAllPending 的解析竞争由 resolved CAS 保证恰一次。
func (c *WSClient) drainOutboxOnClose() {
	for {
		select {
		case f := <-c.outbox:
			if f.entry == nil && f.gw == nil {
				continue
			}
			if f.entry != nil {
				c.resolveEntry(f.entry, f.key, AckResult{Err: "connection closed"}, Event{})
			} else {
				c.finishGroupWait(f.gw, GroupSendResult{Logical: f.logical, Outcome: "conn_closed"}, true, Event{})
			}
		default:
			return
		}
	}
}

// writeOutbound 实际写出一帧（5s 硬期限），并按帧种类收口成功/失败语义：
// sends → 恰一次解析在途表项（释放调度闸）；acks → 成功补发事件与计数。
func (c *WSClient) writeOutbound(f outFrame) {
	_ = c.conn.SetWriteDeadline(time.Now().Add(writeDeadline))
	err := c.conn.WriteMessage(websocket.BinaryMessage, f.data)
	if err != nil {
		// 失败分类沿用旧同步写口径：本地主动关闭/取消期间 → conn_closed；纯写错误 → write_fail
		reason := "write failed"
		if c.closing.Load() {
			reason = "connection closed"
		}
		// EvWriteFail 恰一次补发（旧口径：写出失败事实必须落盘，无论解析竞争谁赢）
		switch {
		case f.entry != nil:
			c.emitWriteFailOnce(&f.entry.wfailEmitted, f.logical, f.clientMsgID)
		case f.gw != nil:
			c.emitWriteFailOnce(&f.gw.wfailEmitted, f.logical, f.clientMsgID)
		}
		switch {
		case f.entry != nil:
			// c2c：SendC2CAwaitAck 的终态映射统一计 SendFailures，这里不重复计数
			c.resolveEntry(f.entry, f.key, AckResult{Err: reason}, Event{})
		case f.gw != nil:
			outcome := "write_fail"
			if reason == "connection closed" {
				outcome = "conn_closed"
			}
			c.finishGroupWait(f.gw, GroupSendResult{Logical: f.logical, Outcome: outcome}, true, Event{})
		case f.ackEvent != nil:
			SendFailures.WithLabelValues("ack_write").Inc()
		}
		return
	}
	if f.ackEvent != nil {
		// acks：成功计数 + 补发事件；已读回执走独立计数（rsent 事件区分语义）
		if f.kind == ofReadReceipt {
			ReadReceiptsSent.Inc()
			if s := c.sinkv(); s != nil {
				ev := *f.ackEvent
				if ev.TS == 0 {
					ev.TS = nowMs()
				}
				s.Emit(ev)
			}
			return
		}
		ClientAcksSent.Inc()
		if s := c.sinkv(); s != nil {
			ev := *f.ackEvent
			if ev.TS == 0 {
				ev.TS = nowMs()
			}
			s.Emit(ev)
			ProfileDeliveryAcks.WithLabelValues(ev.Kind).Inc()
		}
		return
	}
	// sends：写出成功事实（R04-6：EvWire=写出完成；冒烟 SendGroup 无等待项不产事件）
	MessagesSent.WithLabelValues(f.kind).Inc()
	if f.entry != nil || f.gw != nil {
		if s := c.sinkv(); s != nil {
			s.Emit(Event{T: EvWire, TS: nowMs(), Logical: f.logical, FrameBytes: f.frameBytes,
				Kind: f.kind, ClientMsgID: f.clientMsgID})
		}
	}
}

func nowMs() int64 { return time.Now().UnixMilli() }

// ---- C2C 发送（同步等待版：冒烟路径与测试复用）----

// SendC2CAwaitAck 发送 C2C 并等待服务端 ACK（按 clientMsgId 匹配）。
// 确认=code=1∧status=1∧ID 匹配；code!=1 → Err 非空且保留 Code。
func (c *WSClient) SendC2CAwaitAck(toUID int64, content string, ackTimeout time.Duration) *AckResult {
	ch := make(chan AckResult, 1)
	c.SendC2CAsync(toUID, content, "", ackTimeout, func(r C2CSendResult) {
		res := AckResult{MsgId: r.ServerMsgID, Code: r.Code}
		switch r.Outcome {
		case "confirmed":
		case "timeout":
			res.Err = "server ack timeout"
			ServerAckTimeouts.Inc()
		case "unknown":
			res.Err = fmt.Sprintf("ack unknown code=%d", r.Code)
		case "conn_closed":
			res.Err = "connection closed while waiting ack"
		default: // write_fail 等
			res.Err = "send failed: " + r.Outcome
			SendFailures.WithLabelValues("c2c_write").Inc()
		}
		ch <- res
	})
	r := <-ch
	return &r
}

// SendC2C 发送 C2C 消息（fire-and-forget；mixed 冒烟场景沿用）
func (c *WSClient) SendC2C(toUID int64, content string) error {
	go func() {
		c.SendC2CAwaitAck(toUID, content, 10*time.Second)
	}()
	return nil
}

// SendGroup 冒烟路径 fire-and-forget 群发送（不等待 type=7；正式路径用 SendGroupAsync）。
// 走出站队列（单写者）；同步仅报构建/积压失败，真实写失败经 SendFailures 计数。
func (c *WSClient) SendGroup(groupID int64, content string) error {
	frame, err := BuildGroupFrame(c.userID, groupID, content)
	if err != nil {
		return err
	}
	if !c.enqueueOutbox(outFrame{data: frame, kind: ofGroupSend, frameBytes: len(frame)}) {
		return fmt.Errorf("send outbox full")
	}
	return nil
}

// resolveEntry 完成一条 C2C 等待：CAS 恰一次；入表仅作注册表（R05-1 竞态安全）。
// 返回是否由本次调用完成（false=已被其他路径完成或从未入表）。
func (c *WSClient) resolveEntry(entry *pendingEntry, key string, res AckResult, ev Event) bool {
	if !entry.resolved.CompareAndSwap(false, true) {
		return false
	}
	if t := entry.timer.Load(); t != nil {
		t.Stop()
	}
	defer c.waitWG.Done()
	defer markWaitTimerStopped(&entry.timerStopped, &c.liveWaitTimers)
	c.pendingMu.Lock()
	delete(c.pending, key)
	c.pendingMu.Unlock()
	if c.sinkv() != nil && ev.T != "" {
		ev.Logical = entry.logical
		ev.LatencyMs = float64(time.Since(entry.startedAt).Milliseconds())
		ev.ClientMsgID = key // B 批：确认/UNKNOWN/超时事件回填完整 clientMsgId hex（离线关联依据）
		if ev.TS == 0 {
			ev.TS = nowMs()
		}
		c.sinkv().Emit(ev)
		if ev.T == EvConfirm {
			// B 批：确认延迟直方图只由真实匹配的发送起点→确认更新（startedAt=本次发送）
			ProfileConfirms.Inc()
			ProfileConfirmLatencyMs.Observe(ev.LatencyMs)
			AckLatencyMs.Observe(ev.LatencyMs)
		}
		if ev.T == EvTimeout {
			ProfileConfirmTimeouts.Inc()
		}
	}
	entry.done(res)
	return true
}

// lookupPending 查表（不解析）。
func (c *WSClient) lookupPending(key string) (*pendingEntry, bool) {
	c.pendingMu.Lock()
	defer c.pendingMu.Unlock()
	e, ok := c.pending[key]
	return e, ok
}

// ---- 接收循环（分类驱动）----

func (c *WSClient) receiveLoop() {
	defer c.wg.Done()
	c.conn.SetReadLimit(10240)
	for {
		_, data, err := c.conn.ReadMessage()
		if err != nil {
			// 读失败=连接终止（对端断开/网络错误/本地关闭）。
			// 非本地主动关闭 → 异常断开观测（R05-2：准确结束 Done 与在线状态）。
			if !c.closing.Load() && c.sinkv() != nil {
				// ch08 S5 诊断：记录读错误原文 + 连接存活时长（区分 RST/超时/静默）
				c.sinkv().Emit(Event{T: EvConn, TS: nowMs(), Recipient: uint64(c.userID),
					Detail: "closed_abnormal", Conn: strconv.FormatInt(c.userID, 10),
					Reason: fmt.Sprintf("%s|age=%dms", err.Error(), time.Since(c.createdAt).Milliseconds())})
			}
			c.shutdown()
			c.failAllPending("connection closed")
			c.failGroupWait("connection closed")
			return
		}
		cls, err := ClassifyFrame(data)
		if err != nil {
			ProtocolErrors.WithLabelValues("parse_response").Inc()
			if c.sinkv() != nil {
				c.sinkv().Emit(Event{T: EvProtocolError, TS: nowMs(), Reason: "parse"})
			}
			continue
		}
		MessagesReceived.WithLabelValues(cls.RawType.String()).Inc()
		switch cls.Class {
		case ClassC2CAckConfirm:
			c.handleC2CConfirm(cls)
		case ClassC2CDeliveryReceipt:
			// 送达回执：只计事件，绝不消费在途等待（09 §1）；B 批：回执帧自带 clientMsgId
			if c.sinkv() != nil {
				// 方向按回执帧字段记录：from=帧 from，to=帧 to
				rcpt := Event{T: EvDeliveryRcpt, TS: nowMs(), Code: cls.Code,
					ServerMsgID: cls.C2CAck.GetMsgId(), Sender: cls.C2CAck.GetFrom(),
					Recipient: cls.C2CAck.GetTo(), ClientMsgID: cmidHex(cls.C2CAck.GetClientMsgId())}
				c.sinkv().Emit(rcpt)
			}
		case ClassC2CAckUnknown:
			c.handleC2CUnknown(cls)
		case ClassC2CPush:
			c.handleC2CPush(cls)
		case ClassGroupSendOK, ClassGroupSendReject, ClassGroupSendUnknown:
			c.handleGroupSendResp(cls)
		case ClassGroupAckResp:
			// type=9 响应只是送达 ACK 的服务端回执，不消费 type=7 等待（07 §6）
			if c.sinkv() != nil {
				c.sinkv().Emit(Event{T: "gackresp", TS: nowMs(), Code: cls.Code})
			}
		case ClassGroupPush:
			c.handleGroupPush(cls)
		case ClassReadReceiptPush:
			c.handleReadReceiptPush(cls)
		case ClassPushIllegal:
			ProtocolErrors.WithLabelValues("illegal_push").Inc()
			if c.sinkv() != nil {
				c.sinkv().Emit(Event{T: EvIllegalPush, TS: nowMs(), Code: cls.Code})
			}
		default:
			if c.onMsg != nil {
				c.onMsg(cls.RawType, nil, 0)
			}
		}
	}
}

// shutdown 恰一次地结束连接（R05-2）。R3：先收口连接与在线计数，最后才发布 Done——
// 等待方看到 Done 时，其承诺的状态（连接已关、计数已减、异常标记已定）全部成立。
func (c *WSClient) shutdown() {
	c.shutdownOnce.Do(func() {
		c.abnormalClose.Store(!c.closing.Load()) // R2-3：异常断开来自实际关闭路径，非固定 0
		_ = c.conn.Close()
		ConnectionsActive.Dec()
		close(c.done) // 完成通知在状态收口之后
	})
}

// AbnormalClosed 是否发生过非本地主动断开（R2-3 连接统计用）。
func (c *WSClient) AbnormalClosed() bool { return c.abnormalClose.Load() }

// Close 本地主动关闭（幂等、并发安全）：先置 closing 再收口，再清等待。
func (c *WSClient) Close() {
	c.closing.Store(true)
	c.waitMu.Lock() // 等已开始的注册完成；后续注册观察 closing 并直接失败
	c.waitMu.Unlock()
	c.shutdown()
	c.failAllPending("connection closed")
	c.failGroupWait("connection closed")
	c.wg.Wait()
	c.waitWG.Wait()
}

func (c *WSClient) handleC2CConfirm(cls *Classified) {
	ack := cls.C2CAck
	key := fmt.Sprintf("%x", ack.GetClientMsgId())
	entry, ok := c.lookupPending(key)
	if !ok || !c.resolveEntry(entry, key, AckResult{MsgId: ack.GetMsgId(), Code: 1}, Event{T: EvConfirm, ServerMsgID: ack.GetMsgId()}) {
		if !ok {
			c.emitUnmatched(cls.Code, ack)
		}
		return
	}
	ServerAcksOk.Inc()
}

func (c *WSClient) handleC2CUnknown(cls *Classified) {
	ack := cls.C2CAck
	key := fmt.Sprintf("%x", ack.GetClientMsgId())
	entry, ok := c.lookupPending(key)
	if !ok {
		c.emitUnmatched(cls.Code, ack)
		return
	}
	c.resolveEntry(entry, key, AckResult{Err: fmt.Sprintf("ack unknown code=%d", cls.Code), Code: cls.Code}, Event{T: EvUnknown, Code: cls.Code})
}

// emitUnmatched 未知 clientMsgId 的 ACK：不消费任何等待，计观测项；
// 保留协议可得字段（完整 cmid/serverMsgId/帧 from-to 方向），无字段不虚构。
func (c *WSClient) emitUnmatched(code int32, ack *pb.C2CAckReq) {
	ProtocolErrors.WithLabelValues("ack_unmatched").Inc()
	if c.sinkv() != nil {
		c.sinkv().Emit(Event{T: EvUnmatchedAck, TS: nowMs(), Code: code,
			ServerMsgID: ack.GetMsgId(), Sender: ack.GetFrom(), Recipient: ack.GetTo(),
			ClientMsgID: cmidHex(ack.GetClientMsgId())})
	}
}

func (c *WSClient) handleC2CPush(cls *Classified) {
	push := cls.C2CPush
	PushReceived.Inc()

	var dup bool
	if c.sinkv() != nil {
		dup = c.sinkv().IsDupPush(PushDupKey(uint64(c.userID), push.GetMsgId()))
	} else {
		c.lastPushMu.Lock()
		dup = c.lastPushMsgId == push.GetMsgId()
		c.lastPushMsgId = push.GetMsgId()
		c.lastPushMu.Unlock()
	}
	if dup {
		PushDuplicates.Inc()
	}
	if c.sinkv() != nil {
		ev := Event{T: EvPush, TS: nowMs(), Recipient: uint64(c.userID), Sender: push.GetFrom(),
			ServerMsgID: push.GetMsgId(), Kind: "c2c", Dup: dup, MsgID: push.GetMsgId()}
		ev.ClientMsgID = cmidHex(push.GetClientMsgId()) // B 批：完整 16 字节才关联；缺失/不合法留空
		if runID, snd, seq, ok := ParseContentMarker(push.GetContent()); ok {
			ev.Logical = LogicalID(runID, snd, seq)
		}
		c.sinkv().Emit(ev)
		ProfilePush.WithLabelValues("c2c").Inc()
	}

	// 合法推送一律回送达 ACK（重复推送也回——压测器可靠性策略，区别于当前 SDK）。
	// ACK 只入队：读循环绝不做同步写——否则 TCP 背压会把「读不到下一条推送/ACK」
	// 和「这条 ACK 写不出」焊死在同一 goroutine 上（ch08 批 E 之前 ACK 延迟暴增的根源）。
	ackFrame, err := BuildC2CAckFrame(push.GetClientMsgId(), push.GetMsgId(), push.GetTo(), push.GetFrom())
	if err != nil {
		ProtocolErrors.WithLabelValues("build_ack").Inc()
		return
	}
	// T1：已读标记（比例命中则记账；满批/超时冲刷 type=14 水位线回执）
	c.maybeMarkRead(fmt.Sprintf("c:%d", push.GetFrom()), ChatTypeC2C, int64(push.GetFrom()), push.GetMsgId())
	ackEv := Event{T: EvDeliveryAck, Kind: "c2c", MsgID: push.GetMsgId(),
		ServerMsgID: push.GetMsgId(), Sender: push.GetTo(), Recipient: push.GetFrom(),
		ClientMsgID: cmidHex(push.GetClientMsgId())}
	if !c.enqueueOutbox(outFrame{data: ackFrame, kind: ofC2CAck, ackEvent: &ackEv}) {
		SendFailures.WithLabelValues("ack_outbox_full").Inc()
		return
	}
}

func (c *WSClient) handleGroupPush(cls *Classified) {
	push := cls.GroupPush
	PushReceived.Inc()
	var dup bool
	if c.sinkv() != nil {
		dup = c.sinkv().IsDupPush(PushDupKey(uint64(c.userID), push.GetMsgId()))
	}
	if c.sinkv() != nil {
		ev := Event{T: EvPush, TS: nowMs(), Recipient: uint64(c.userID), Sender: push.GetFrom(),
			ServerMsgID: push.GetMsgId(), Kind: "group", Dup: dup,
			Echo: push.GetFrom() == uint64(c.userID)}
		if runID, snd, seq, ok := ParseContentMarker(push.GetContent()); ok {
			ev.Logical = LogicalID(runID, snd, seq)
		}
		c.sinkv().Emit(ev)
		ProfilePush.WithLabelValues("group").Inc()
	}

	// 群推送逐条回 GROUP_ACK(status=3)，自己的回显也回（09 §2）；ACK 只入队（同 c2c）
	ackFrame, err := BuildGroupAckFrame(push.GetMsgId(), uint64(c.userID), push.GetGroupId(), AckStatusDelivered)
	if err != nil {
		ProtocolErrors.WithLabelValues("build_group_ack").Inc()
		return
	}
	// T1：群已读标记（to=groupId，chatType=2）
	c.maybeMarkRead(fmt.Sprintf("g:%d", push.GetGroupId()), ChatTypeGroup, int64(push.GetGroupId()), push.GetMsgId())
	// C 卡第 0 项：补 ACK 执行者（Sender=self）与服务端消息 ID；
	// 逻辑 ID 取自推送内容标识（与 push 同源），取不到则留空，不虚构 cmid/成员回执
	groupAck := Event{T: EvDeliveryAck, Kind: "group", MsgID: push.GetMsgId(),
		ServerMsgID: push.GetMsgId(), Sender: uint64(c.userID)}
	if runID, snd, seq, ok := ParseContentMarker(push.GetContent()); ok {
		groupAck.Logical = LogicalID(runID, snd, seq)
	}
	if !c.enqueueOutbox(outFrame{data: ackFrame, kind: ofGroupAck, ackEvent: &groupAck}) {
		SendFailures.WithLabelValues("ack_outbox_full").Inc()
	}
}

// handleReadReceiptPush 收到 type=15 已读回执推送（发送方视角：对方读到了水位线）。
// 只计事件与指标，不消费任何在途等待；往返时延由回放按 rsent/rrcp 的 smid 关联计算。
func (c *WSClient) handleReadReceiptPush(cls *Classified) {
	rrcp := cls.Rrcp
	ReadReceiptPushes.Inc()
	if c.sinkv() != nil {
		kind := "c2c"
		if rrcp.GetChatType() == ChatTypeGroup {
			kind = "group"
		}
		c.sinkv().Emit(Event{T: EvReadReceiptPush, TS: nowMs(), Kind: kind,
			Sender: rrcp.GetFromUserId(), Recipient: rrcp.GetToUserId(),
			ServerMsgID: rrcp.GetLastReadMsgId()})
	}
}

// ---- 连接关闭清理 ----

func (c *WSClient) failAllPending(reason string) {
	c.pendingMu.Lock()
	entries := make(map[string]*pendingEntry, len(c.pending))
	for k, v := range c.pending {
		entries[k] = v
	}
	c.pendingMu.Unlock()
	for k, e := range entries {
		c.resolveEntry(e, k, AckResult{Err: reason}, Event{})
	}
}

func (c *WSClient) failGroupWait(reason string) {
	// 连接失败按 07 §6 退役群发送；reason 仅用于诊断（事件里以 conn_closed 终态呈现）
	c.finishGroupWait(nil, GroupSendResult{Outcome: "conn_closed"}, true, Event{})
}
