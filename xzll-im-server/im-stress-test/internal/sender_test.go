package internal

import (
	"net/http"
	"net/http/httptest"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	pb "im-stress-test/internal/proto"

	"github.com/gorilla/websocket"
	"google.golang.org/protobuf/proto"
)

// 发送状态机行为测试（07 §6 / 09 §1/§3）：code 校验、status=3 分计、
// 群单在途/退役/迟到 stray/type=9 干扰、群推送回 ACK、重复推送再 ACK。
// 可编程假服务：script 收到每条上行帧后可下发任意响应；测试也可主动 push。

type fakeUplink struct {
	Type    pb.MsgType
	Payload []byte
}

type fakeIMServer struct {
	host   string
	uplink chan fakeUplink

	mu    sync.Mutex
	conn  *websocket.Conn // 最新连接（send 下发目标）
	conns []*websocket.Conn

	script atomic.Pointer[func(fakeUplink, func(pb.MsgType, int32, []byte))] // 可热换脚本
}

// setScript 测试中替换响应脚本。
func (f *fakeIMServer) setScript(s func(up fakeUplink, send func(pb.MsgType, int32, []byte))) {
	f.script.Store(&s)
}

// dropAll 服务端强制断开全部连接（无关闭帧，模拟异常断连）。
func (f *fakeIMServer) dropAll() {
	f.mu.Lock()
	defer f.mu.Unlock()
	for _, c := range f.conns {
		_ = c.Close()
	}
	f.conns = nil
	f.conn = nil
}

func (f *fakeIMServer) send(typ pb.MsgType, code int32, payload []byte) {
	frame, _ := proto.Marshal(&pb.ImProtoResponse{Type: typ, Payload: payload, Code: code})
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.conn != nil {
		_ = f.conn.WriteMessage(websocket.BinaryMessage, frame)
	}
}

func startFakeIMServer(t *testing.T, script func(up fakeUplink, send func(pb.MsgType, int32, []byte))) *fakeIMServer {
	t.Helper()
	f := &fakeIMServer{uplink: make(chan fakeUplink, 64)}
	f.script.Store(&script)
	mux := http.NewServeMux()
	mux.HandleFunc("/websocket", func(w http.ResponseWriter, r *http.Request) {
		conn, err := (&websocket.Upgrader{}).Upgrade(w, r, nil)
		if err != nil {
			return
		}
		f.mu.Lock()
		f.conn = conn
		f.conns = append(f.conns, conn)
		f.mu.Unlock()
		defer func() {
			f.mu.Lock()
			if f.conn == conn {
				f.conn = nil
			}
			f.mu.Unlock()
			conn.Close()
		}()
		for {
			_, data, err := conn.ReadMessage()
			if err != nil {
				return
			}
			req := &pb.ImProtoRequest{}
			if err := proto.Unmarshal(data, req); err != nil {
				continue
			}
			up := fakeUplink{Type: req.GetType(), Payload: req.GetPayload()}
			select {
			case f.uplink <- up:
			default:
			}
			if s := f.script.Load(); s != nil && *s != nil {
				(*s)(up, f.send)
			}
		}
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	f.host = trimHTTP(srv.URL)
	return f
}

func newTestClient(t *testing.T, f *fakeIMServer) (*WSClient, *Collector) {
	t.Helper()
	el, err := NewEventLog(t.TempDir(), EventLogOptions{ChanSize: 256, ShardLines: 1000})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = el.Close() })
	col := NewCollector(el, 4096)
	c, err := NewWSClient(f.host, 2001, "tok", nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(c.Close)
	c.SetSink(col)
	return c, col
}

func waitResult[T any](t *testing.T, ch chan T, d time.Duration) T {
	t.Helper()
	select {
	case v := <-ch:
		return v
	case <-time.After(d):
		t.Fatalf("%v 内未收到结果", d)
		return *new(T)
	}
}

// 1. code!=1（ID 匹配、status=1）→ 受理 UNKNOWN，不算成功
func TestSenderC2CCodeErrorIsUnknown(t *testing.T) {
	f := startFakeIMServer(t, func(up fakeUplink, send func(pb.MsgType, int32, []byte)) {
		if up.Type == pb.MsgType_C2C_SEND {
			s := &pb.C2CSendReq{}
			_ = proto.Unmarshal(up.Payload, s)
			ack, _ := proto.Marshal(&pb.C2CAckReq{ClientMsgId: s.GetClientMsgId(), MsgId: 77, Status: 1})
			send(pb.MsgType_C2C_ACK, 500, ack)
		}
	})
	c, col := newTestClient(t, f)
	res := c.SendC2CAwaitAck(2002, "hello", 2*time.Second)
	if res.Err == "" {
		t.Fatal("code=500 不得计为发送成功")
	}
	if res.Code != 500 {
		t.Fatalf("UNKNOWN 应保留 code=500，得到 %d", res.Code)
	}
	if got := col.Get(EvUnknown); got != 1 {
		t.Fatalf("应记录 1 条受理 UNKNOWN 事件，得到 %d", got)
	}
}

// 2. status=3 送达回执先到：不消费等待、单独计事件；随后 status=1 确认
func TestSenderStatus3ReceiptSeparate(t *testing.T) {
	f := startFakeIMServer(t, func(up fakeUplink, send func(pb.MsgType, int32, []byte)) {
		if up.Type == pb.MsgType_C2C_SEND {
			s := &pb.C2CSendReq{}
			_ = proto.Unmarshal(up.Payload, s)
			rcpt, _ := proto.Marshal(&pb.C2CAckReq{ClientMsgId: s.GetClientMsgId(), MsgId: 88, Status: 3})
			send(pb.MsgType_C2C_ACK, 1, rcpt)
			ack, _ := proto.Marshal(&pb.C2CAckReq{ClientMsgId: s.GetClientMsgId(), MsgId: 88, Status: 1})
			send(pb.MsgType_C2C_ACK, 1, ack)
		}
	})
	c, col := newTestClient(t, f)
	res := c.SendC2CAwaitAck(2002, "hello", 2*time.Second)
	if res.Err != "" {
		t.Fatalf("后到的 status=1 应确认成功: %s", res.Err)
	}
	if got := col.Get(EvDeliveryRcpt); got != 1 {
		t.Fatalf("送达回执应单独计 1 条事件，得到 %d", got)
	}
	if got := col.Get(EvConfirm); got != 1 {
		t.Fatalf("确认事件应 1 条，得到 %d", got)
	}
}

// 3. 未知 ID 的 ACK：不误确认，计 unmatched；正确 ID 随后确认
func TestSenderUnmatchedAckIgnored(t *testing.T) {
	f := startFakeIMServer(t, func(up fakeUplink, send func(pb.MsgType, int32, []byte)) {
		if up.Type == pb.MsgType_C2C_SEND {
			s := &pb.C2CSendReq{}
			_ = proto.Unmarshal(up.Payload, s)
			random, _ := NewClientMsgId()
			bad, _ := proto.Marshal(&pb.C2CAckReq{ClientMsgId: random, MsgId: 1, Status: 1})
			send(pb.MsgType_C2C_ACK, 1, bad)
			good, _ := proto.Marshal(&pb.C2CAckReq{ClientMsgId: s.GetClientMsgId(), MsgId: 66, Status: 1})
			send(pb.MsgType_C2C_ACK, 1, good)
		}
	})
	c, col := newTestClient(t, f)
	res := c.SendC2CAwaitAck(2002, "hello", 2*time.Second)
	if res.Err != "" || res.MsgId != 66 {
		t.Fatalf("未知 ID ACK 不得消费等待，正确 ACK 应确认: %+v", res)
	}
	if got := col.Get(EvUnmatchedAck); got != 1 {
		t.Fatalf("unmatched ACK 应计 1 条，得到 %d", got)
	}
}

// 4. 群发送 type=7 code=1 空 payload → 确认且槽释放（可继续发下一条）
func TestSenderGroupSuccessReleasesSlot(t *testing.T) {
	f := startFakeIMServer(t, func(up fakeUplink, send func(pb.MsgType, int32, []byte)) {
		if up.Type == pb.MsgType_GROUP_SEND {
			send(pb.MsgType_GROUP_SEND, 1, nil)
		}
	})
	c, _ := newTestClient(t, f)
	done := make(chan GroupSendResult, 2)
	c.SendGroupAsync(9001, "g1", "runT:0:1", 2*time.Second, func(r GroupSendResult) { done <- r })
	r1 := waitResult(t, done, 2*time.Second)
	if r1.Outcome != "confirmed" {
		t.Fatalf("type=7 code=1 应确认，得到 %s", r1.Outcome)
	}
	c.SendGroupAsync(9001, "g2", "runT:0:2", 2*time.Second, func(r GroupSendResult) { done <- r })
	r2 := waitResult(t, done, 2*time.Second)
	if r2.Outcome != "confirmed" {
		t.Fatalf("槽释放后第二条应可发且确认，得到 %s", r2.Outcome)
	}
	if c.GroupRetired() {
		t.Fatal("成功路径不得退役")
	}
}

// 5. 群明确拒绝 code=-1：终态 rejected、不退役、可继续发送
func TestSenderGroupRejectNoRetire(t *testing.T) {
	f := startFakeIMServer(t, func(up fakeUplink, send func(pb.MsgType, int32, []byte)) {
		if up.Type == pb.MsgType_GROUP_SEND {
			send(pb.MsgType_GROUP_SEND, -1, nil)
		}
	})
	c, _ := newTestClient(t, f)
	done := make(chan GroupSendResult, 2)
	c.SendGroupAsync(9001, "g1", "runT:0:1", 2*time.Second, func(r GroupSendResult) { done <- r })
	r := waitResult(t, done, 2*time.Second)
	if r.Outcome != "rejected" || r.Code != -1 {
		t.Fatalf("code=-1 应终态 rejected 保留 code，得到 %+v", r)
	}
	if c.GroupRetired() {
		t.Fatal("明确拒绝（入 MQ 前）不退役连接")
	}
	c.SendGroupAsync(9001, "g2", "runT:0:2", 2*time.Second, func(r GroupSendResult) { done <- r })
	if r2 := waitResult(t, done, 2*time.Second); r2.Outcome != "rejected" {
		t.Fatalf("拒绝后应可继续发送，得到 %s", r2.Outcome)
	}
}

// 6. 群受理 UNKNOWN code=-2：终态 unknown + 退役；再发直接 retired
func TestSenderGroupUnknownRetires(t *testing.T) {
	f := startFakeIMServer(t, func(up fakeUplink, send func(pb.MsgType, int32, []byte)) {
		if up.Type == pb.MsgType_GROUP_SEND {
			send(pb.MsgType_GROUP_SEND, -2, nil)
		}
	})
	c, col := newTestClient(t, f)
	done := make(chan GroupSendResult, 2)
	c.SendGroupAsync(9001, "g1", "runT:0:1", 2*time.Second, func(r GroupSendResult) { done <- r })
	r := waitResult(t, done, 2*time.Second)
	if r.Outcome != "unknown" || r.Code != -2 {
		t.Fatalf("code=-2 应终态 unknown 保留 code，得到 %+v", r)
	}
	if !c.GroupRetired() {
		t.Fatal("受理 UNKNOWN 必须退役发送连接")
	}
	c.SendGroupAsync(9001, "g2", "runT:0:2", 2*time.Second, func(r GroupSendResult) { done <- r })
	if r2 := waitResult(t, done, 2*time.Second); r2.Outcome != "retired" {
		t.Fatalf("退役连接再发应直接 retired，得到 %s", r2.Outcome)
	}
	if got := col.Get(EvUnknown); got != 1 {
		t.Fatalf("应记录 1 条 UNKNOWN 事件，得到 %d", got)
	}
}

// 7. 群超时：终态 timeout + 退役；迟到 type=7 只计 stray 不得确认任何消息
func TestSenderGroupTimeoutRetireLateStray(t *testing.T) {
	f := startFakeIMServer(t, nil)
	c, col := newTestClient(t, f)
	done := make(chan GroupSendResult, 2)
	c.SendGroupAsync(9001, "g1", "runT:0:1", 150*time.Millisecond, func(r GroupSendResult) { done <- r })
	r := waitResult(t, done, 2*time.Second)
	if r.Outcome != "timeout" {
		t.Fatalf("无响应应超时，得到 %s", r.Outcome)
	}
	if !c.GroupRetired() {
		t.Fatal("超时必须退役")
	}
	// 迟到响应：只计 stray，不产生任何确认事件
	f.send(pb.MsgType_GROUP_SEND, 1, nil)
	deadline := time.Now().Add(500 * time.Millisecond)
	for time.Now().Before(deadline) && col.Get(EvStrayResp) == 0 {
		time.Sleep(10 * time.Millisecond)
	}
	if got := col.Get(EvStrayResp); got != 1 {
		t.Fatalf("迟到 type=7 应计 1 条 stray，得到 %d", got)
	}
	if got := col.Get(EvConfirm); got != 0 {
		t.Fatalf("迟到响应不得确认任何消息，确认事件 %d", got)
	}
}

// 8. type=9 响应不消费 type=7 等待；type=7 随后仍确认
func TestSenderType9NotConsumeType7(t *testing.T) {
	f := startFakeIMServer(t, func(up fakeUplink, send func(pb.MsgType, int32, []byte)) {
		if up.Type == pb.MsgType_GROUP_SEND {
			send(pb.MsgType_GROUP_ACK, 1, nil) // 先发 type=9 干扰
		}
	})
	c, _ := newTestClient(t, f)
	done := make(chan GroupSendResult, 1)
	c.SendGroupAsync(9001, "g1", "runT:0:1", 2*time.Second, func(r GroupSendResult) { done <- r })
	// type=9 到达后等待槽必须仍挂起（不产生终态）
	select {
	case r := <-done:
		t.Fatalf("type=9 不得消费 type=7 等待，却得到终态 %s", r.Outcome)
	case <-time.After(200 * time.Millisecond):
	}
	// 随后 type=7 code=1 应正确确认
	f.send(pb.MsgType_GROUP_SEND, 1, nil)
	r := waitResult(t, done, 2*time.Second)
	if r.Outcome != "confirmed" {
		t.Fatalf("type=7 code=1 应确认，得到 %s", r.Outcome)
	}
}

// 9. 群推送（他人 + 自己回显）逐条回 type=9 送达 ACK：userId=自己、status=3（wire 值）
func TestSenderGroupPushRepliesAckIncludingEcho(t *testing.T) {
	f := startFakeIMServer(t, nil)
	_, col := newTestClient(t, f)
	content, _ := BuildContent("runT", 0, 1, 64)
	// 他人消息
	p1, _ := proto.Marshal(&pb.GroupMsgPush{MsgId: 501, From: 1000, GroupId: 9001, Content: content})
	f.send(pb.MsgType_GROUP_MSG_PUSH, 1, p1)
	// 自己回显
	p2, _ := proto.Marshal(&pb.GroupMsgPush{MsgId: 501, From: 2001, GroupId: 9001, Content: content})
	f.send(pb.MsgType_GROUP_MSG_PUSH, 1, p2)

	acks := readN(t, f.uplink, 2, 2*time.Second)
	for i, up := range acks {
		if up.Type != pb.MsgType_GROUP_ACK {
			t.Fatalf("第 %d 条上行应为 GROUP_ACK，得到 %v", i, up.Type)
		}
		ga := &pb.GroupAckReq{}
		if err := proto.Unmarshal(up.Payload, ga); err != nil {
			t.Fatal(err)
		}
		if ga.GetMsgId() != 501 || ga.GetUserId() != 2001 || ga.GetGroupId() != 9001 {
			t.Fatalf("群 ACK 字段不符: %+v", ga)
		}
		if ga.GetStatus() != 3 { // wire 值字面量
			t.Fatalf("群送达 ACK status 应为 3，得到 %d", ga.GetStatus())
		}
	}
	// 事件：他人 1 条 + 回显 1 条（Echo 标记区分）
	var pushes []Event
	_ = col.Close()
	if err := ReplayEvents(col.log.Dir(), func(ev Event) error {
		if ev.T == EvPush {
			pushes = append(pushes, ev)
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if len(pushes) != 2 {
		t.Fatalf("应记录 2 条推送事件，得到 %d", len(pushes))
	}
	echoCount := 0
	for _, p := range pushes {
		if p.Recipient != 2001 || p.ServerMsgID != 501 {
			t.Fatalf("推送事件字段不符: %+v", p)
		}
		if p.Echo {
			echoCount++
		}
	}
	if echoCount != 1 {
		t.Fatalf("应恰 1 条回显事件（含 Echo 标记），得到 %d", echoCount)
	}
}

// 10. 重复推送：再次回 ACK；事件 Dup 标记、不增唯一接收
func TestSenderDupPushAckedAgain(t *testing.T) {
	f := startFakeIMServer(t, nil)
	_, col := newTestClient(t, f)
	content, _ := BuildContent("runT", 3, 9, 64)
	push, _ := proto.Marshal(&pb.C2CMsgPush{MsgId: 601, From: 2002, To: 2001, Content: content})
	f.send(pb.MsgType_C2C_MSG_PUSH, 1, push)
	f.send(pb.MsgType_C2C_MSG_PUSH, 1, push)

	acks := readN(t, f.uplink, 2, 2*time.Second)
	for i, up := range acks {
		if up.Type != pb.MsgType_C2C_ACK {
			t.Fatalf("第 %d 条上行应为 C2C_ACK（重复推送也要回 ACK），得到 %v", i, up.Type)
		}
	}
	var pushes []Event
	_ = col.Close()
	if err := ReplayEvents(col.log.Dir(), func(ev Event) error {
		if ev.T == EvPush {
			pushes = append(pushes, ev)
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if len(pushes) != 2 || !pushes[1].Dup || pushes[0].Dup {
		t.Fatalf("第二条推送事件应 Dup=true、首条 Dup=false: %+v", pushes)
	}
	if pushes[0].Logical != LogicalID("runT", 3, 9) {
		t.Fatalf("推送事件应以内容标识关联 logicalId，得到 %s", pushes[0].Logical)
	}
}

func readN(t *testing.T, ch chan fakeUplink, n int, d time.Duration) []fakeUplink {
	t.Helper()
	var out []fakeUplink
	deadline := time.After(d)
	for len(out) < n {
		select {
		case up := <-ch:
			out = append(out, up)
		case <-deadline:
			t.Fatalf("%v 内只收到 %d/%d 条上行", d, len(out), n)
		}
	}
	return out
}
