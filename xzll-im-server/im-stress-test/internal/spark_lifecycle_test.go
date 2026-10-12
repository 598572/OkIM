package internal

import (
	"bufio"
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"path/filepath"
	"strconv"
	"testing"
	"time"

	"github.com/prometheus/client_golang/prometheus/testutil"
)

// Spark 中断测试在此续接；复用已有 fake，不连接真实 IM。
func nativeCollector(t *testing.T, c *WSClient) *Collector {
	t.Helper()
	el, err := NewEventLog(t.TempDir(), EventLogOptions{ChanSize: 256})
	if err != nil {
		t.Fatal(err)
	}
	sink := NewCollector(el, 256)
	c.SetSink(sink)
	t.Cleanup(func() { c.Close(); _ = sink.Close() })
	return sink
}

func nativeAwait(t *testing.T, done <-chan struct{}, what string) {
	t.Helper()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatalf("%s 未在 1 秒内结束", what)
	}
}

func nativeSend(c *WSClient, ctx context.Context, group bool, done func(string)) {
	if group {
		c.SendGroupAsyncWithContext(ctx, 9001, "cancel", "native:0:1", 10*time.Second,
			func(r GroupSendResult) { done(r.Outcome) })
		return
	}
	c.SendC2CAsyncWithContext(ctx, 2002, "cancel", "native:0:1", 10*time.Second,
		func(r C2CSendResult) { done(r.Outcome) })
}

func TestNativeSendCancelWaitingWriteGate(t *testing.T) {
	for _, group := range []bool{false, true} {
		t.Run(strconv.FormatBool(group), func(t *testing.T) {
			c, f := testWSClientOverFakeConn(t, true)
			sink := nativeCollector(t, c)
			// G2 契约：取消粒度=派发计划。已入队的帧照常写出，取消不关闭连接、
			// 不产生 wfail；在途终态由 ACK 超时收口（这里用短超时验证）。
			first, _, _, err := BuildC2CSendFrame(2001, 2002, "first")
			if err != nil {
				t.Fatal(err)
			}
			if !c.enqueueOutbox(outFrame{data: first, kind: ofC2CSend, frameBytes: len(first)}) {
				t.Fatal("占位帧入队应成功")
			}
			nativeAwait(t, f.wroteCh, "首条写进入阻塞")
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			result := make(chan string, 2)
			nativeSend(c, ctx, group, func(s string) { result <- s }) // G2 后入队即返回
			waitFor(t, time.Second, func() bool { return sink.Get(EvStart) == 1 }, "第二条已发起")
			cancel()
			// 取消不断开连接：第二条仍被写出（wire），无 wfail
			f.releaseWrite()
			waitFor(t, 2*time.Second, func() bool { return sink.Get(EvWire) == 1 }, "取消后已入队帧照常写出")
			if sink.Get(EvWriteFail) != 0 {
				t.Fatalf("取消不得产生 wfail：%d", sink.Get(EvWriteFail))
			}
			// Close 收口在途（fake 无响应）；终态恰一次、无残留
			c.Close()
			select {
			case got := <-result:
				if got != "conn_closed" {
					t.Fatalf("Close 收口终态=%s", got)
				}
			case <-time.After(2 * time.Second):
				t.Fatal("Close 应收口在途")
			}
			if len(result) != 0 || c.PendingCount() != 0 || c.GroupInFlight() || c.UnstoppedWaitTimers() != 0 {
				t.Fatal("取消+Close 后不得残留等待/timer")
			}
		})
	}
}

func TestNativeSendCancelBlockedWrite(t *testing.T) {
	for _, group := range []bool{false, true} {
		t.Run(strconv.FormatBool(group), func(t *testing.T) {
			c, f := testWSClientOverFakeConn(t, true)
			sink := nativeCollector(t, c)
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			result := make(chan string, 2)
			nativeSend(c, ctx, group, func(s string) { result <- s }) // G2 后入队即返回
			nativeAwait(t, f.wroteCh, "业务写进入阻塞")
			cancel()
			// G2 契约：单发取消不打断写（写中断=Close）。
			select {
			case r := <-result:
				t.Fatalf("取消不得打断已入队写，得到 %s", r)
			case <-time.After(150 * time.Millisecond):
			}
			// Close 才是打断者：毫秒级收口并恰一次回调
			start := time.Now()
			c.Close()
			select {
			case got := <-result:
				if got != "conn_closed" {
					t.Fatalf("Close 终态=%s", got)
				}
			case <-time.After(2 * time.Second):
				t.Fatal("Close 应打断阻塞写并收口")
			}
			if elapsed := time.Since(start); elapsed > 1500*time.Millisecond {
				t.Fatalf("Close 打断应毫秒级，实际 %v", elapsed)
			}
			if len(result) != 0 || c.PendingCount() != 0 || c.GroupInFlight() || c.UnstoppedWaitTimers() != 0 {
				t.Fatal("Close 后等待/timer 不得残留")
			}
			if sink.Get(EvStart) != 1 || sink.Get(EvWire) != 0 {
				t.Fatalf("事件应 start=1 wire=0，得到 %d/%d", sink.Get(EvStart), sink.Get(EvWire))
			}
		})
	}
}

func TestNativeDispatcherCancelAbortsInFlightSend(t *testing.T) {
	for _, group := range []bool{false, true} {
		t.Run(strconv.FormatBool(group), func(t *testing.T) {
			c, f := testWSClientOverFakeConn(t, true)
			sink := nativeCollector(t, c)
			cfg := DispatcherConfig{Plan: []PlannedSend{{Seq: 1}, {OffsetMs: 100, Seq: 2}},
				PerConnInflight: 1, GlobalInflightMax: 1, AckTimeout: 300 * time.Millisecond,
				ContentSize: 256, RunID: "native", C2CPeers: []int64{2002}}
			if group {
				cfg.GroupID = 9001
			}
			disp := NewDispatcher(cfg, sink, []*WSClient{c})
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			done := make(chan error, 1)
			go func() { done <- disp.Run(ctx) }()
			nativeAwait(t, f.wroteCh, "dispatcher 写阻塞")
			cancel()
			select {
			case err := <-done:
				if !errors.Is(err, context.Canceled) {
					t.Fatalf("dispatcher 取消结果=%v", err)
				}
			case <-time.After(time.Second):
				t.Fatal("dispatcher 未自行打断阻塞写退出")
			}
			if f.writeCount() != 2 || sink.Get(EvStart) != 1 || sink.Get(EvWire) != 0 {
				t.Fatalf("取消后有迟到写：writes=%d start=%d wire=%d", f.writeCount(), sink.Get(EvStart), sink.Get(EvWire))
			}
			// G2 契约：取消只阻断派发；在途许可由 ACK 超时（300ms）收口归还
			waitFor(t, 2*time.Second, func() bool {
				return len(disp.globalSem) == 0 && len(disp.slots[0].sem) == 0
			}, "dispatcher 在途许可归还")
		})
	}
}

func TestNativeRunnerJoinsBlockedDispatcher(t *testing.T) {
	for _, stop := range []string{"phase", "caller", "signal", "deadline"} {
		t.Run(stop, func(t *testing.T) {
			clients := make([]*WSClient, 2)
			fakes := make([]*fakeNetConn, 2)
			for i := range clients {
				clients[i], fakes[i] = testWSClientOverFakeConn(t, true)
				clients[i].userID = int64(2001 + i)
				t.Cleanup(clients[i].Close)
			}
			prof := testProfile(t, "m1", 2)
			prof.AccountsFile = writeAccounts(t, 2)
			prof.Steady, prof.Drain = 200*time.Millisecond, 50*time.Millisecond
			if stop == "deadline" {
				prof.deadlineOverride = 150 * time.Millisecond
			}
			deps := RunnerDeps{
				Login: func(_ context.Context, username, password string) (*LoginResult, error) {
					n, _ := strconv.Atoi(username[1:])
					return &LoginResult{UID: int64(2000 + n)}, nil
				},
				Dial: func(_ context.Context, _ string, uid int64, _ string) (*WSClient, error) {
					return clients[uid-2001], nil
				},
			}
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			sig := make(chan struct{})
			type runResult struct {
				rep *RunReport
				err error
			}
			done := make(chan runResult, 1)
			go func() { r, err := RunScenario(ctx, prof, "native", deps, sig); done <- runResult{r, err} }()
			nativeAwait(t, fakes[0].wroteCh, "runner 首条写阻塞")
			if stop == "caller" {
				cancel()
			}
			if stop == "signal" {
				close(sig)
			}
			var r runResult
			select {
			case r = <-done:
			case <-time.After(time.Second):
				t.Fatal("runner 不得等 2 秒宽限后遗留 dispatcher")
			}
			if r.err != nil {
				t.Fatal(r.err)
			}
			if r.rep.WireWritten != 0 || r.rep.Cleanup.ConnectionsClosed != 2 || !r.rep.Cleanup.TimersStopped ||
				!r.rep.Cleanup.PendingEmpty || !r.rep.Cleanup.GroupSlotsEmpty {
				t.Fatalf("取消后事实/清理错误：wire=%d cleanup=%+v", r.rep.WireWritten, r.rep.Cleanup)
			}
			if stop != "phase" && r.rep.Outcome != OutcomeAborted {
				t.Fatalf("取消 outcome=%s", r.rep.Outcome)
			}
			if stop == "deadline" && r.rep.StopReason != StopDeadline {
				t.Fatalf("deadline reason=%s", r.rep.StopReason)
			}
			if err := ReplayEvents(filepath.Join(prof.ResultsDir, "native", "events"), func(ev Event) error {
				// G2 后写出/收口簿记在 writer goroutine 异步落地：允许 load_end 后 500ms 内的
				// 收尾事实（泄漏的 dispatcher 会产生无界迟到事件，500ms 窗口仍可捕获）。
				if (ev.T == EvWire || ev.T == EvWriteFail || ev.T == EvStart) && ev.TS > r.rep.PhaseTimes["load_end"]+500 {
					t.Errorf("load_end+500ms 后仍有发送事件：%+v", ev)
				}
				return nil
			}); err != nil {
				t.Fatal(err)
			}
		})
	}
}

func TestNativeCloseWaitsForTimerCallback(t *testing.T) {
	for _, group := range []bool{false, true} {
		t.Run(strconv.FormatBool(group), func(t *testing.T) {
			c, _ := testWSClientOverFakeConn(t, false)
			entered, release := make(chan struct{}), make(chan struct{})
			callback := func() { close(entered); <-release }
			if group {
				c.SendGroupAsync(9001, "timer", "", 10*time.Millisecond, func(GroupSendResult) { callback() })
			} else {
				c.SendC2CAsync(2002, "timer", "", 10*time.Millisecond, func(C2CSendResult) { callback() })
			}
			nativeAwait(t, entered, "timer 回调进入")
			if c.UnstoppedWaitTimers() == 0 {
				t.Error("timer 回调未结束却已宣告全部停止")
			}
			closed := make(chan struct{})
			go func() { defer close(closed); c.Close() }()
			nativeAwait(t, c.Done(), "底层连接关闭")
			select {
			case <-closed:
				t.Error("Close 提前返回，timer 回调仍可继续访问事件日志")
			case <-time.After(30 * time.Millisecond):
			}
			close(release)
			nativeAwait(t, closed, "timer 回调清理")
			if c.UnstoppedWaitTimers() != 0 {
				t.Fatal("回调完成后 timer 未归零")
			}
		})
	}
}

func TestNativeDonePublishesClosedState(t *testing.T) {
	f := newFakeNetConn(false)
	f.setBlockClose()
	c := newWSClientOverConn(t, f)
	before := testutil.ToFloat64(ConnectionsActive)
	done := make(chan struct{})
	go func() { defer close(done); c.Close() }()
	nativeAwait(t, f.enteredClose, "底层 Close 闸门")
	select {
	case <-c.Done():
		t.Error("底层关闭未结束时提前发布 Done")
	default:
	}
	f.releaseCloseFn()
	nativeAwait(t, done, "Close")
	nativeAwait(t, c.Done(), "Done")
	if got := testutil.ToFloat64(ConnectionsActive); got != before-1 {
		t.Fatalf("在线计数=%v，期望=%v", got, before-1)
	}
	if c.AbnormalClosed() {
		t.Fatal("主动关闭被误记为异常")
	}
}

func TestNativeSettleDialCancelBranchClosesSuccess(t *testing.T) {
	c, f := testWSClientOverFakeConn(t, false)
	defer c.Close()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	ch := make(chan dialResult, 1)
	closing := make(chan struct{})
	done := make(chan dialResult, 1)
	go func() {
		conn, err := settleDial(ctx, ch, func() { _ = f.Close(); close(closing) })
		done <- dialResult{conn, err}
	}()
	cancel()
	nativeAwait(t, closing, "已进入拨号取消分支")
	ch <- dialResult{conn: c.conn}
	select {
	case got := <-done:
		if got.conn != nil || !errors.Is(got.err, context.Canceled) {
			t.Fatalf("取消分支交回了成功：%+v", got)
		}
	case <-time.After(time.Second):
		t.Fatal("取消分支未回收结果")
	}
}

func TestNativeDialCancelClosesStalledUpgrade(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	accepted := make(chan net.Conn, 1)
	go func() {
		c, err := ln.Accept()
		if err == nil {
			accepted <- c
		}
	}()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	done := make(chan error, 1)
	go func() {
		c, err := NewWSClientContext(ctx, ln.Addr().String(), 2001, "fake", nil)
		if c != nil {
			c.Close()
		}
		done <- err
	}()
	var peer net.Conn
	select {
	case peer = <-accepted:
	case <-time.After(time.Second):
		t.Fatal("本地握手未建 TCP")
	}
	defer peer.Close()
	_ = peer.SetReadDeadline(time.Now().Add(time.Second))
	if _, err := http.ReadRequest(bufio.NewReader(peer)); err != nil {
		t.Fatal(err)
	}
	cancel() // 已读到 Upgrade 请求，服务端始终不返回 101。
	select {
	case err := <-done:
		if !errors.Is(err, context.Canceled) {
			t.Fatalf("握手取消错误=%v", err)
		}
	case <-time.After(time.Second):
		t.Fatal("取消未打断 HTTP Upgrade")
	}
	if _, err := peer.Read(make([]byte, 1)); !errors.Is(err, io.EOF) {
		t.Fatalf("拨号返回后对端应收到 EOF，得到 %v", err)
	}
}

// 保留健康场景的阶段边界回归；失败时输出未核清消息的原始事件供定位。
func TestNativeHealthyBoundaryClosure(t *testing.T) {
	for _, scenario := range []string{"m1", "g1"} {
		t.Run(scenario, func(t *testing.T) {
			members := []int64{3001, 3002, 3003, 3004}
			fc := newFakeCluster(t, members)
			prof := testProfile(t, scenario, 4)
			prof.AccountsFile = writeAccounts(t, 4)
			prof.Warmup, prof.Steady, prof.Drain = 0, time.Second, 100*time.Millisecond
			prof.groupMembers = []uint64{3001, 3002, 3003, 3004}
			rep, err := RunScenario(context.Background(), prof, "native-boundary", fakeLoginDeps(fc, 3000), nil)
			if err != nil {
				t.Fatal(err)
			}
			events := map[string][]Event{}
			confirmed := map[string]bool{}
			if err := ReplayEvents(filepath.Join(prof.ResultsDir, "native-boundary", "events"), func(ev Event) error {
				if ev.T == EvSched && (ev.TS < rep.PhaseTimes["load_start"] || ev.TS >= rep.PhaseTimes["steady_end"]) {
					t.Errorf("计划应处于共享阶段时钟内部：%+v phases=%v", ev, rep.PhaseTimes)
				}
				if ev.Logical != "" {
					events[ev.Logical] = append(events[ev.Logical], ev)
				}
				if ev.T == EvConfirm {
					confirmed[ev.Logical] = true
				}
				return nil
			}); err != nil {
				t.Fatal(err)
			}
			if rep.Outcome == OutcomePass && rep.Scheduled == 10 && rep.Started == 10 && rep.WireWritten == 10 && rep.Confirmed == 10 {
				return
			}
			for lid, es := range events {
				if !confirmed[lid] {
					t.Logf("未确认 %s: %+v", lid, es)
				}
			}
			t.Fatalf("健康边界场景 %s %v scheduled=%d started=%d wire=%d confirmed=%d phases=%v", rep.Outcome, rep.Violations,
				rep.Scheduled, rep.Started, rep.WireWritten, rep.Confirmed, rep.PhaseTimes)
		})
	}
}

func TestNativeDispatcherUsesRunnerOrigin(t *testing.T) {
	c, _ := testWSClientOverFakeConn(t, false)
	sink := nativeCollector(t, c)
	origin := time.Now().Add(-30 * time.Millisecond)
	d := NewDispatcher(DispatcherConfig{StartTime: origin, Plan: []PlannedSend{{Seq: 1}},
		AckTimeout: time.Second, ContentSize: 256, RunID: "native-origin", C2CPeers: []int64{2002}}, sink, []*WSClient{c})
	if err := d.Run(context.Background()); err != nil {
		t.Fatal(err)
	}
	c.Close()
	if err := sink.Close(); err != nil {
		t.Fatal(err)
	}
	var scheduled int
	if err := ReplayEvents(sink.log.Dir(), func(ev Event) error {
		if ev.T == EvSched {
			scheduled++
			if ev.TS != origin.UnixMilli() {
				t.Errorf("计划起点被重置：got=%d want=%d", ev.TS, origin.UnixMilli())
			}
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if scheduled != 1 {
		t.Fatalf("应记录一条原始计划，得到%d", scheduled)
	}
}
