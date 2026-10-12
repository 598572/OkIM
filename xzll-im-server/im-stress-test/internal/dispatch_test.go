package internal

import (
	"context"
	"runtime"
	"testing"
	"time"

	pb "im-stress-test/internal/proto"

	"google.golang.org/protobuf/proto"
)

// 发压调度（07 §6 / 08 §5.2）：固定到达速率、双层在途闸、not_started 不补发、
// goroutine 有界；假服务拖慢 ACK → scheduled 不变、notStarted 上升、INVALID_GENERATOR。

type dispatchFixture struct {
	sink    *Collector
	events  []Event
	dispatch *Dispatcher
}

func runDispatch(t *testing.T, f *fakeIMServer, plan []PlannedSend, perConn, global int, ackMode string) *dispatchFixture {
	t.Helper()
	el, err := NewEventLog(t.TempDir(), EventLogOptions{ChanSize: 1024, ShardLines: 10000})
	if err != nil {
		t.Fatal(err)
	}
	sink := NewCollector(el, 1<<16)
	client, err := NewWSClient(f.host, 2001, "tok", nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(client.Close)
	client.SetSink(sink)

	d := NewDispatcher(DispatcherConfig{
		Plan:               plan,
		PerConnInflight:    perConn,
		GlobalInflightMax:  global,
		AckTimeout:         1 * time.Second,
		ContentSize:        64,
		RunID:              "runD",
		C2CPeers:           []int64{2002},
	}, sink, []*WSClient{client})
	if err := d.Run(context.Background()); err != nil {
		t.Fatalf("调度失败: %v", err)
	}
	// 等全部终态落定（超时 1s 兜底）
	time.Sleep(1200 * time.Millisecond)
	if err := sink.Close(); err != nil {
		t.Fatal(err)
	}
	client.Close() // 显式收口（R05：泄漏检查前必须完成关闭）
	<-client.Done()
	var evs []Event
	if err := ReplayEvents(el.Dir(), func(ev Event) error { evs = append(evs, ev); return nil }); err != nil {
		t.Fatal(err)
	}
	return &dispatchFixture{sink: sink, events: evs, dispatch: d}
}

// 1. 上游拖慢 ACK：scheduled 不变、started 被在途闸限制、not_started 上升、INVALID_GENERATOR
func TestDispatchSlowServerInvalidGenerator(t *testing.T) {
	// 假服务对 C2C_SEND 不回 ACK（拖满在途槽）
	f := startFakeIMServer(t, func(up fakeUplink, send func(pb.MsgType, int32, []byte)) {})
	plan := BuildRatePlan(0, 1*time.Second, 20, 1) // 20 条/1s，1 个发送者
	fx := runDispatch(t, f, plan, 4, 32, "noack")

	var sched, started, nstart int64
	for _, ev := range fx.events {
		switch ev.T {
		case EvSched:
			sched++
		case EvStart:
			started++
		case EvNotStarted:
			nstart++
		}
	}
	if sched != 20 {
		t.Fatalf("scheduled 应保持 20（不因上游变慢降低计划），得到 %d", sched)
	}
	if started != 4 {
		t.Fatalf("单连接在途上限 4 → started 应 4，得到 %d", started)
	}
	if nstart != 16 {
		t.Fatalf("槽满应记 not_started 16，得到 %d", nstart)
	}
	// 4 条在途最终超时（1s ack-timeout）
	var timeouts int64
	for _, ev := range fx.events {
		if ev.T == EvTimeout {
			timeouts++
		}
	}
	if timeouts != 4 {
		t.Fatalf("4 条在途应超时终态，得到 %d", timeouts)
	}

	stats, err := Reconcile(fx.events, DeliveryModel{Kind: "c2c", SenderUIDs: []uint64{2001}, C2CPeer: map[int]uint64{0: 2002}}, ReconOptions{MaxEvents: 100000})
	if err != nil {
		t.Fatal(err)
	}
	oc, v := JudgeOutcome(JudgeInput{
		Scenario: "m1", StopReason: StopCompleted, Stats: stats,
		Conn: ConnectionStats{LoginAttempts: 1, LoginOK: 1, HandshakeAttempts: 1, HandshakeOK: 1, TargetOnline: 1, SteadyMinOnline: 1},
		SLO: defaultSLO(), CleanupOK: true,
		Model: DeliveryModel{Kind: "c2c", SenderUIDs: []uint64{2001}, C2CPeer: map[int]uint64{0: 2002}},
	})
	if oc != OutcomeInvalidGenerator {
		t.Fatalf("发压不达标应 INVALID_GENERATOR，得到 %s %v", oc, v)
	}
	if !containsViolation(v, "generator_ratio_overall") {
		t.Fatalf("应含 generator_ratio_overall: %v", v)
	}
}

// 2. 正常路径：全量发起并确认；调度延迟可接受
func TestDispatchHappyPath(t *testing.T) {
	f := startFakeIMServer(t, func(up fakeUplink, send func(pb.MsgType, int32, []byte)) {
		if up.Type == pb.MsgType_C2C_SEND {
			s := &pb.C2CSendReq{}
			_ = proto.Unmarshal(up.Payload, s)
			ack, _ := proto.Marshal(&pb.C2CAckReq{ClientMsgId: s.GetClientMsgId(), MsgId: 77, Status: 1})
			send(pb.MsgType_C2C_ACK, 1, ack)
		}
	})
	plan := BuildRatePlan(0, 1*time.Second, 20, 1)
	fx := runDispatch(t, f, plan, 8, 32, "ack")

	var sched, started, conf int64
	for _, ev := range fx.events {
		switch ev.T {
		case EvSched:
			sched++
		case EvStart:
			started++
		case EvConfirm:
			conf++
		}
	}
	if sched != 20 || started != 20 || conf != 20 {
		t.Fatalf("正常路径 20/20/20，得到 sched=%d started=%d conf=%d", sched, started, conf)
	}
	stats, err := Reconcile(fx.events, DeliveryModel{Kind: "c2c", SenderUIDs: []uint64{2001}, C2CPeer: map[int]uint64{0: 2002}}, ReconOptions{MaxEvents: 100000})
	if err != nil {
		t.Fatal(err)
	}
	if stats.SchedDelayP99Ms == nil || *stats.SchedDelayP99Ms > 100 {
		t.Fatalf("调度延迟 P99 应 ≤100ms 且有样本，得到 %v", stats.SchedDelayP99Ms)
	}
}

// 3. goroutine 有界：调度结束并关闭连接后不泄漏（对比运行前后）
func TestDispatchNoGoroutineLeak(t *testing.T) {
	before := runtime.NumGoroutine()
	f := startFakeIMServer(t, func(up fakeUplink, send func(pb.MsgType, int32, []byte)) {
		if up.Type == pb.MsgType_C2C_SEND {
			s := &pb.C2CSendReq{}
			_ = proto.Unmarshal(up.Payload, s)
			ack, _ := proto.Marshal(&pb.C2CAckReq{ClientMsgId: s.GetClientMsgId(), MsgId: 77, Status: 1})
			send(pb.MsgType_C2C_ACK, 1, ack)
		}
	})
	plan := BuildRatePlan(0, 500*time.Millisecond, 30, 1)
	runDispatch(t, f, plan, 8, 32, "ack")
	time.Sleep(300 * time.Millisecond)
	after := runtime.NumGoroutine()
	if after > before+2 {
		t.Fatalf("goroutine 泄漏：前 %d 后 %d", before, after)
	}
}

// 4. 群调度：退役连接不再派发，记 not_started(sender_retired)。
// 两阶段确定性构造：先用 1 条计划触发 -2 UNKNOWN 退役并等待完成，再派发整份计划。
func TestDispatchGroupRetiredSkipsSender(t *testing.T) {
	f := startFakeIMServer(t, func(up fakeUplink, send func(pb.MsgType, int32, []byte)) {
		if up.Type == pb.MsgType_GROUP_SEND {
			send(pb.MsgType_GROUP_SEND, -2, nil) // 受理 UNKNOWN → 退役
		}
	})
	el, err := NewEventLog(t.TempDir(), EventLogOptions{ChanSize: 1024, ShardLines: 10000})
	if err != nil {
		t.Fatal(err)
	}
	sink := NewCollector(el, 1<<16)
	client, err := NewWSClient(f.host, 2001, "tok", nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(client.Close)
	client.SetSink(sink)

	newDisp := func(plan []PlannedSend) *Dispatcher {
		return NewDispatcher(DispatcherConfig{
			Plan: plan, PerConnInflight: 1, GlobalInflightMax: 4,
			AckTimeout: 500 * time.Millisecond, ContentSize: 64, RunID: "runD",
			GroupID: 9001, // 群模式：type=7 单在途
		}, sink, []*WSClient{client})
	}

	// 阶段1：单条计划 → -2 UNKNOWN → 退役（等待退役生效，消除时序竞态）
	if err := newDisp(BuildRatePlan(0, 1*time.Second, 1, 1)).Run(context.Background()); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(3 * time.Second)
	for !client.GroupRetired() && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	if !client.GroupRetired() {
		t.Fatal("code=-2 应已退役发送连接")
	}

	// 阶段2：退役连接上的整份计划 → 全部 not_started[sender_retired]，零发起
	if err := newDisp(BuildRatePlan(0, 1*time.Second, 10, 1)).Run(context.Background()); err != nil {
		t.Fatal(err)
	}
	time.Sleep(200 * time.Millisecond)
	_ = sink.Close()
	var evs []Event
	if err := ReplayEvents(el.Dir(), func(ev Event) error { evs = append(evs, ev); return nil }); err != nil {
		t.Fatal(err)
	}
	var started, nstartRetired int64
	for _, ev := range evs {
		switch {
		case ev.T == EvStart:
			started++ // 阶段1 的 1 条
		case ev.T == EvNotStarted && ev.Reason == "sender_retired":
			nstartRetired++
		}
	}
	if started != 1 || nstartRetired != 10 {
		t.Fatalf("阶段2 应零发起、10 条 sender_retired；started=%d retired=%d", started, nstartRetired)
	}
}
