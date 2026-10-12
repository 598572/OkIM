package internal

import (
	"context"
	"net/url"
	"testing"
	"time"

	"github.com/gorilla/websocket"
	"github.com/prometheus/client_golang/prometheus/testutil"
)

// R3 剩余反例（针对当前真实代码先测，实际失败原样保存后修复）：
// 1) 拨号取消竞态不得交回已关闭连接；2) Done 不得早于状态收口发布；
// 3) 截止前重复集合的统计不得依赖回放顺序。

// 1a) settleDial 并发成功/取消边界（确定性）：成功结果与已取消 ctx 同时就绪——
// select 随机选分支，50 次必命中取消分支；取消分支必须收口连接并返回取消错误，
// 凡返回成功，连接必须可用。
func TestSettleDialCancelClosesConn(t *testing.T) {
	hitCancel, hitSuccess := 0, 0
	for i := 0; i < 50; i++ {
		f := newFakeNetConn(false)
		c := newWSClientOverConn(t, f)
		ctx, cancel := context.WithCancel(context.Background())
		cancel() // 已取消：两分支同时就绪
		ch := make(chan dialResult, 1)
		ch <- dialResult{conn: c.conn, err: nil} // 内层成功已就绪
		got, serr := settleDial(ctx, ch, func() {})
		if serr != nil {
			hitCancel++
			if got != nil {
				t.Fatalf("第 %d 次：取消分支不得交回连接", i)
			}
			continue
		}
		hitSuccess++
		if perr := got.WriteControl(0x9, nil, time.Now().Add(time.Second)); perr != nil {
			t.Fatalf("第 %d 次：返回成功但连接已死（取消分支交回了已关闭连接）: %v", i, perr)
		}
		_ = got.Close()
	}
	if hitCancel == 0 || hitSuccess == 0 {
		t.Fatalf("50 次随机分支应同时覆盖取消与成功两路径，得到 cancel=%d success=%d", hitCancel, hitSuccess)
	}
}

// 1b) 端到端取消时机覆盖（握手前后/进行中）：凡成功，连接可用。
func TestDialCancelNeverReturnsClosedConn(t *testing.T) {
	fc := newFakeCluster(t, nil)
	for i := 0; i < 20; i++ {
		ctx, cancel := context.WithCancel(context.Background())
		go func() {
			time.Sleep(time.Duration(i%4) * time.Millisecond)
			cancel()
		}()
		c, err := NewWSClientContext(ctx, fc.host, 2001, "tok", nil)
		if err != nil {
			continue // 取消先到：错误返回合法
		}
		if perr := c.conn.WriteControl(0x9, nil, time.Now().Add(time.Second)); perr != nil {
			t.Fatalf("第 %d 次：返回成功但连接已死: %v", i, perr)
		}
		c.Close()
		cancel()
	}
}

// 2) Done 发布顺序：进入关闭闸门（底层 Close 阻塞）期间 Done 不得提前发布；
// 释放后 Done 发布时，在线计数必须已收口。
func TestDoneNotPublishedBeforeStateFinalized(t *testing.T) {
	f := newFakeNetConn(false)
	f.setBlockClose()
	c := newWSClientOverConn(t, f)
	before := testutil.ToFloat64(ConnectionsActive)
	if before != 1 {
		t.Fatalf("前置：新建连接后在线计数应 1，得到 %v", before)
	}
	go c.Close()
	select {
	case <-f.enteredClose:
	case <-time.After(2 * time.Second):
		t.Fatal("未进入关闭闸门")
	}
	select {
	case <-c.Done():
		t.Fatal("Done 不得在连接关闭与在线计数收口完成前发布（先 close(done) 后 conn.Close 的旧顺序）")
	case <-time.After(200 * time.Millisecond):
		// 关闭仍阻塞且 Done 未发布：顺序正确
	}
	f.releaseCloseFn()
	select {
	case <-c.Done():
	case <-time.After(2 * time.Second):
		t.Fatal("释放后 Done 应发布")
	}
	if v := testutil.ToFloat64(ConnectionsActive); v != before-1 {
		t.Fatalf("Done 发布时在线计数必须已收口（%v → 期望 %v）", v, before-1)
	}
}

// 3) 截止前重复集合：真实首达在 DeliveryDeadline 前、重推在截止后——
// 两种回放顺序都必须得到 valid=1、dup=0、截止后另列 1。
func TestReconSteadyDupOrderIndependentAcrossDeadline(t *testing.T) {
	base := int64(50_000_000)
	steadyStart := base + 1000
	steadyEnd := steadyStart + 10_000
	deadline := steadyEnd + 60_000
	lid := LogicalID("runT", 0, 1)
	head := []Event{
		Event{T: EvSched, TS: steadyStart, Logical: lid},
		Event{T: EvStart, TS: steadyStart + 1, Logical: lid, Sender: 2001, Recipient: 2002},
		Event{T: EvWire, TS: steadyStart + 2, Logical: lid},
		Event{T: EvConfirm, TS: steadyStart + 10, Logical: lid},
	}
	first := Event{Seq: 1, T: EvPush, TS: steadyStart + 100, Logical: lid, Sender: 2001, Recipient: 2002}
	repush := Event{Seq: 9, T: EvPush, TS: deadline + 5, Logical: lid, Sender: 2001, Recipient: 2002}
	for name, pushes := range map[string][]Event{
		"先首达后重推": {first, repush},
		"先重推后首达": {repush, first},
	} {
		evs := append(append([]Event(nil), head...), pushes...)
		st, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 1_000_000,
			SteadyStartMs: steadyStart, SteadyEndMs: steadyEnd, DeliveryDeadlineMs: deadline})
		if err != nil {
			t.Fatal(err)
		}
		if st.SteadyValidRecvEvents != 1 || st.SteadyDuplicateEvents != 0 {
			t.Fatalf("%s：截止前接收应为 valid=1 dup=0（真实首达在截止前、重推在截止后），得到 valid=%d dup=%d",
				name, st.SteadyValidRecvEvents, st.SteadyDuplicateEvents)
		}
		if st.PostDeadlineRecvEvents != 1 {
			t.Fatalf("%s：截止后重推应另列 1，得到 %d", name, st.PostDeadlineRecvEvents)
		}
		if st.UniqueReceived != 1 || st.DuplicateEvents != 1 {
			t.Fatalf("%s：全轮唯一 1/重复 1 不随顺序改变，得到 unique=%d dup=%d",
				name, st.UniqueReceived, st.DuplicateEvents)
		}
	}
}

// newWSClientOverConn 在给定 fake conn 上构造客户端（复用自动握手）。
func newWSClientOverConn(t *testing.T, f *fakeNetConn) *WSClient {
	t.Helper()
	u, _ := url.Parse("ws://fake.local/websocket?userId=2001")
	wconn, _, err := websocket.NewClient(f, u, nil, 1024, 1024)
	if err != nil {
		t.Fatal(err)
	}
	return newWSClientWithConn(wconn, 2001)
}
