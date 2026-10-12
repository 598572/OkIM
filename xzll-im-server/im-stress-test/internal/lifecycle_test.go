package internal

import (
	"context"
	"sync"
	"testing"
	"time"

	pb "im-stress-test/internal/proto"

	"github.com/prometheus/client_golang/prometheus/testutil"
	"google.golang.org/protobuf/proto"
)

// R05-2/R05-3 生命周期与调度正确性：并发 Close、异常断开准确下线、
// 调度停顿不补发、ctx 取消、写失败是 started-not-wired 而非 not_started。

// R05-2：两次与并发 Close 均安全，不重复 close(channel)、不重复扣在线计数。
func TestCloseIdempotentAndConcurrent(t *testing.T) {
	f := startFakeIMServer(t, nil)
	c, _ := newTestClient(t, f)
	var wg sync.WaitGroup
	for i := 0; i < 5; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			c.Close() // 不得 panic（send on closed channel / close of closed channel）
		}()
	}
	wg.Wait()
	c.Close() // 再来一次
	if v := testutil.ToFloat64(ConnectionsActive); v != 0 {
		t.Fatalf("Close 后在线计数应归零，得到 %f（重复扣减会变负）", v)
	}
	select {
	case <-c.Done():
	default:
		t.Fatal("Close 后 Done 必须已关闭")
	}
}

// R05-2：服务端主动断连 → Done 关闭、在线计数递减、conn_event 记异常断开。
func TestAbnormalDisconnectMarksOffline(t *testing.T) {
	f := startFakeIMServer(t, nil)
	c, col := newTestClient(t, f)
	if v := testutil.ToFloat64(ConnectionsActive); v != 1 {
		t.Fatalf("建连后在线计数应 1，得到 %f", v)
	}
	f.dropAll() // 服务端强制断开全部连接

	deadline := time.After(3 * time.Second)
	for {
		select {
		case <-c.Done():
			// 已观测断开
		case <-deadline:
			t.Fatal("3s 内未观测到异常断开（Done 未关闭）")
		}
		break
	}
	// 在线计数归零
	if v := testutil.ToFloat64(ConnectionsActive); v != 0 {
		t.Fatalf("异常断开后在线计数应归零，得到 %f", v)
	}
	// 事件里有 closed_abnormal
	_ = col.Close()
	abnormal := 0
	if err := ReplayEvents(col.log.Dir(), func(ev Event) error {
		if ev.T == EvConn && ev.Detail == "closed_abnormal" {
			abnormal++
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if abnormal != 1 {
		t.Fatalf("应记录 1 条 closed_abnormal 事件，得到 %d", abnormal)
	}
}

// R05-3：单次派发人为停顿 2s → 后续计划过期，全部记 late_dispatch，不补发突刺。
func TestDispatchStallNoCatchUpBurst(t *testing.T) {
	f := startFakeIMServer(t, func(up fakeUplink, send func(pb.MsgType, int32, []byte)) {
		if up.Type == pb.MsgType_C2C_SEND {
			s := &pb.C2CSendReq{}
			_ = proto.Unmarshal(up.Payload, s)
			ack, _ := proto.Marshal(&pb.C2CAckReq{ClientMsgId: s.GetClientMsgId(), MsgId: 77, Status: 1})
			send(pb.MsgType_C2C_ACK, 1, ack)
		}
	})
	el, _ := NewEventLog(t.TempDir(), EventLogOptions{ChanSize: 1024, ShardLines: 10000})
	sink := NewCollector(el, 1<<16)
	client, err := NewWSClient(f.host, 2001, "tok", nil)
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	client.SetSink(sink)

	plan := BuildRatePlan(0, 1*time.Second, 10, 1) // 10 条/1s
	d := NewDispatcher(DispatcherConfig{
		Plan: plan, PerConnInflight: 8, GlobalInflightMax: 32,
		AckTimeout: 1 * time.Second, ContentSize: 64, RunID: "runD",
		C2CPeers: []int64{2002},
		TestDispatchDelay: 2 * time.Second, // 首条派发拖 2s → 其余全部过期
	}, sink, []*WSClient{client})
	if err := d.Run(context.Background()); err != nil {
		t.Fatal(err)
	}
	time.Sleep(300 * time.Millisecond)
	_ = sink.Close()
	var evs []Event
	if err := ReplayEvents(el.Dir(), func(ev Event) error { evs = append(evs, ev); return nil }); err != nil {
		t.Fatal(err)
	}
	var started, late int64
	for _, ev := range evs {
		switch {
		case ev.T == EvStart:
			started++
		case ev.T == EvNotStarted && ev.Reason == "late_dispatch":
			late++
		case ev.T == EvNotStarted:
			t.Fatalf("不应有其他 not_started 原因: %+v", ev)
		}
	}
	if started != 1 {
		t.Fatalf("停顿后只应有首条真正发起（不补发突刺），得到 started=%d", started)
	}
	if late != 9 {
		t.Fatalf("其余 9 条应记 late_dispatch，得到 %d", late)
	}
}

// R05-3：ctx 取消——调度在计划等待期被取消，Run 立即返回，不继续派发。
func TestDispatchCtxCancelDuringWait(t *testing.T) {
	f := startFakeIMServer(t, func(up fakeUplink, send func(pb.MsgType, int32, []byte)) {
		if up.Type == pb.MsgType_C2C_SEND {
			req := &pb.C2CSendReq{}
			_ = proto.Unmarshal(up.Payload, req)
			ack, _ := proto.Marshal(&pb.C2CAckReq{ClientMsgId: req.GetClientMsgId(), MsgId: 77, Status: 1})
			send(pb.MsgType_C2C_ACK, 1, ack)
		}
	})
	el, _ := NewEventLog(t.TempDir(), EventLogOptions{ChanSize: 1024, ShardLines: 10000})
	sink := NewCollector(el, 1<<16)
	client, err := NewWSClient(f.host, 2001, "tok", nil)
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	client.SetSink(sink)

	// 首条已写出且收到确认后取消；后两条明确处于未来，避免把300ms端点的合法派发误判为取消后派发。
	plan := []PlannedSend{{Seq: 1}, {OffsetMs: 10_000, Seq: 2}, {OffsetMs: 30_000, Seq: 3}}
	d := NewDispatcher(DispatcherConfig{
		Plan: plan, PerConnInflight: 8, GlobalInflightMax: 32,
		AckTimeout: time.Second, ContentSize: 64, RunID: "runD", C2CPeers: []int64{2002},
	}, sink, []*WSClient{client})
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	runDone := make(chan error, 1)
	go func() { runDone <- d.Run(ctx) }()
	waitFor(t, 2*time.Second, func() bool { return sink.Get(EvWire) == 1 && sink.Get(EvConfirm) == 1 }, "首条已写出并确认")
	start := time.Now()
	cancel()
	select {
	case err = <-runDone:
	case <-time.After(2 * time.Second):
		t.Fatal("取消后调度器未结束未来计划等待")
	}
	if err != context.Canceled {
		t.Fatalf("取消后应返回 context.Canceled，得到 %v", err)
	}
	if elapsed := time.Since(start); elapsed > 2*time.Second {
		t.Fatalf("取消应立即停止，耗时 %v", elapsed)
	}
	client.Close()
	_ = sink.Close()
	nSched := 0
	if err := ReplayEvents(el.Dir(), func(ev Event) error {
		if ev.T == EvSched {
			nSched++
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if nSched != 1 || sink.Get(EvStart) != 1 || sink.Get(EvWire) != 1 || sink.Get(EvConfirm) != 1 {
		t.Fatalf("取消后不得新增派发：sched=%d start=%d wire=%d confirm=%d", nSched, sink.Get(EvStart), sink.Get(EvWire), sink.Get(EvConfirm))
	}
}

// R04-6/R05-3：写失败 = 已发起未写出（EvStart 有、EvWire 无、终态 wfail），不得伪装 not_started。
func TestSenderWriteFailStartedNotWired(t *testing.T) {
	f := startFakeIMServer(t, nil)
	c, col := newTestClient(t, f)
	f.dropAll() // 服务端消失
	// 等 Done 关闭后再发：writeFrame 必失败
	deadline := time.After(3 * time.Second)
	for {
		select {
		case <-c.Done():
		case <-deadline:
			t.Fatal("等待断开超时")
		}
		break
	}
	done := make(chan C2CSendResult, 1)
	c.SendC2CAsync(2002, "hello", "runT:0:1", 500*time.Millisecond, func(r C2CSendResult) { done <- r })
	r := waitResult(t, done, 2*time.Second)
	if r.Outcome != "write_fail" {
		t.Fatalf("断连后写出失败应终态 write_fail，得到 %s", r.Outcome)
	}
	_ = col.Close()
	var hasStart, hasWire, hasWfail bool
	if err := ReplayEvents(col.log.Dir(), func(ev Event) error {
		switch {
		case ev.T == EvStart && ev.Logical == "runT:0:1":
			hasStart = true
		case ev.T == EvWire && ev.Logical == "runT:0:1":
			hasWire = true
		case ev.T == EvWriteFail && ev.Logical == "runT:0:1":
			hasWfail = true
		case ev.T == EvNotStarted:
			t.Errorf("写失败不得伪装 not_started: %+v", ev)
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if !hasStart || hasWire || !hasWfail {
		t.Fatalf("事件组合应 start=有 wire=无 wfail=有：start=%v wire=%v wfail=%v", hasStart, hasWire, hasWfail)
	}
}
