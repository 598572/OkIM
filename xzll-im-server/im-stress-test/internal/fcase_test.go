package internal

import (
	"strconv"
	"sync/atomic"
	"testing"
	"time"

	pb "im-stress-test/internal/proto"

	"google.golang.org/protobuf/proto"
)

// 正确性用例（07 §5）本地假集群驱动：F0/F3 送达段/F4-delivery/F6/F7。
// 已读/历史/恢复（F1/F2/F4-read/F5）为 E1b，本文件不实现不冒充。

func fcaseCollector(t *testing.T) (*Collector, func() []Event) {
	t.Helper()
	el, err := NewEventLog(t.TempDir(), EventLogOptions{ChanSize: 4096, ShardLines: 100000})
	if err != nil {
		t.Fatal(err)
	}
	col := NewCollector(el, 1<<18)
	return col, func() []Event {
		if err := col.Close(); err != nil {
			t.Fatalf("事件日志关闭异常: %v", err)
		}
		var evs []Event
		if err := ReplayEvents(el.Dir(), func(ev Event) error { evs = append(evs, ev); return nil }); err != nil {
			t.Fatal(err)
		}
		return evs
	}
}

// schedEvent F 用例直发（不经调度器）时补发计划事件，使对账 cohort 成立。
func schedEvent(col *Collector, logical string) {
	col.Emit(Event{T: EvSched, TS: nowMs(), Logical: logical})
}

func dialFcase(t *testing.T, fc *fakeCluster, uid int64, col *Collector) *WSClient {
	t.Helper()
	c, err := NewWSClient(fc.host, uid, "tok", nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(c.Close)
	c.SetSink(col)
	return c
}

// F0：A→B 10 条；B 回送达 ACK 不读。
// 必须得到：10 唯一消息与映射；送达 ACK 10 条；发送方确认 10；status=3 回执 10（与确认分计）。
func TestF0C2CDeliveryOnly(t *testing.T) {
	fc := newFakeCluster(t, nil)
	col, dump := fcaseCollector(t)
	A := dialFcase(t, fc, 2001, col)
	B := dialFcase(t, fc, 2002, col)
	_ = B // B 的接收由 fakeCluster 路由，事件经 sink 记录

	done := make(chan C2CSendResult, 10)
	for k := 1; k <= 10; k++ {
		content, _ := BuildContent("runF0", 0, k, 256)
		A.SendC2CAsync(2002, content, LogicalID("runF0", 0, k), 2*time.Second, func(r C2CSendResult) { done <- r })
	}
	confirmed := 0
	for i := 0; i < 10; i++ {
		r := waitResult(t, done, 3*time.Second)
		if r.Outcome != "confirmed" {
			t.Fatalf("第 %d 条应确认，得到 %s", i, r.Outcome)
		}
		confirmed++
	}
	time.Sleep(300 * time.Millisecond) // 等 B 的 ACK 与 A 的回执事件落盘
	evs := dump()

	var pushes, dacks, drcpts, confirms int
	uniqueByLogical := map[string]bool{}
	for _, ev := range evs {
		switch {
		case ev.T == EvPush && ev.Recipient == 2002:
			pushes++
			uniqueByLogical[ev.Logical] = true
			if !ev.Dup {
				// 首达
			}
		case ev.T == EvDeliveryAck && ev.MsgID != 0:
			dacks++
		case ev.T == EvDeliveryRcpt:
			drcpts++
		case ev.T == EvConfirm:
			confirms++
		}
	}
	if confirmed != 10 || confirms != 10 {
		t.Fatalf("确认应 10：confirmed=%d events=%d", confirmed, confirms)
	}
	if pushes != 10 || len(uniqueByLogical) != 10 {
		t.Fatalf("B 唯一接收应 10（无重复无缺失）：pushes=%d unique=%d", pushes, len(uniqueByLogical))
	}
	if dacks != 10 {
		t.Fatalf("B 应回 10 条送达 ACK（type=2 status=3），得到 %d", dacks)
	}
	if drcpts != 10 {
		t.Fatalf("A 应收到 10 条 status=3 回执（与确认分计），得到 %d", drcpts)
	}
	// 无 READ_RECEIPT 上行（delivery-only 模型不读）
	for _, upType := range fc.uplinks(t) {
		if upType == pb.MsgType_READ_RECEIPT {
			t.Fatal("delivery-only 不得发 READ_RECEIPT")
		}
	}
}

// F3 送达段：10 人群 1 人发 10 条；每人回送达 ACK。
// 必须得到：每条 = 9 他人投递 + 1 回显；全量对账 E=40、无缺失；群 ACK 写出=40。
func TestF3GroupDelivery(t *testing.T) {
	members := []int64{3001, 3002, 3003, 3004, 3005, 3006, 3007, 3008, 3009, 3010}
	fc := newFakeCluster(t, members)
	col, dump := fcaseCollector(t)
	sender := dialFcase(t, fc, 3001, col)
	for _, m := range members[1:] {
		dialFcase(t, fc, m, col)
	}
	time.Sleep(200 * time.Millisecond) // 等全部成员连接注册

	done := make(chan GroupSendResult, 10)
	for k := 1; k <= 10; k++ {
		lid := LogicalID("runF3", 0, k)
		schedEvent(col, lid)
		content, _ := BuildContent("runF3", 0, k, 256)
		sender.SendGroupAsync(9000000001, content, lid, 2*time.Second, func(r GroupSendResult) { done <- r })
		// 单在途：等上一条终态再发下一条
		waitResult(t, done, 3*time.Second)
	}
	time.Sleep(500 * time.Millisecond) // 等广播与各成员 ACK
	evs := dump()

	var peerPush, echoPush, groupAcks int
	unique := map[string]bool{}
	for _, ev := range evs {
		switch {
		case ev.T == EvPush && ev.Kind == "group":
			key := ev.Logical + "|" + strconv.FormatUint(ev.Recipient, 10)
			if unique[key] {
				t.Fatalf("重复投递: %s", key)
			}
			unique[key] = true
			if ev.Echo {
				echoPush++
			} else {
				peerPush++
			}
		case ev.T == EvDeliveryAck && ev.Kind == "group":
			groupAcks++
		}
	}
	if peerPush != 90 || echoPush != 10 {
		t.Fatalf("每条应 9 他人+1 回显：peer=%d echo=%d", peerPush, echoPush)
	}
	if groupAcks != 100 {
		t.Fatalf("全部成员（含发送者）各回 1 条群 ACK=100，得到 %d", groupAcks)
	}
	// 全量对账：E=40、缺失 0
	model := DeliveryModel{Kind: "group", SenderUIDs: []uint64{3001}, GroupMembers: uidSlice(members)}
	st, err := Reconcile(evs, model, ReconOptions{MaxEvents: 1000000})
	if err != nil {
		t.Fatal(err)
	}
	if st.ExpectedTotal != 100 || st.MissingCount != 0 {
		t.Fatalf("E 应 100（10 条 × 10 成员）无缺失：E=%d missing=%d", st.ExpectedTotal, st.MissingCount)
	}
}

// F4-delivery：注入重复推送 + 重复服务端 ACK —— 唯一数不增、重复可观察、重复推送仍回 ACK。
func TestF4DeliveryDuplicates(t *testing.T) {
	fc := newFakeCluster(t, nil)
	col, dump := fcaseCollector(t)
	A := dialFcase(t, fc, 2001, col)
	_ = dialFcase(t, fc, 2002, col)
	time.Sleep(150 * time.Millisecond)

	var dupInjected atomic.Bool
	fc.onC2CSend = func(f *fakeCluster, s *pb.C2CSendReq, fromUID int64) {
		if dupInjected.CompareAndSwap(false, true) {
			msgID := f.lastMsgID()
			// 同一逻辑消息再推一次（同 clientMsgId/msgId）
			push, _ := proto.Marshal(&pb.C2CMsgPush{ClientMsgId: s.GetClientMsgId(), MsgId: msgID, From: s.GetFrom(), To: s.GetTo(), Content: s.GetContent()})
			f.sendTo(int64(s.GetTo()), pb.MsgType_C2C_MSG_PUSH, 1, push)
			// 同一 clientMsgId 再确认一次（重复服务端 ACK）
			ack, _ := proto.Marshal(&pb.C2CAckReq{ClientMsgId: s.GetClientMsgId(), MsgId: msgID, To: s.GetFrom(), Status: 1})
			f.sendTo(fromUID, pb.MsgType_C2C_ACK, 1, ack)
		}
	}
	done := make(chan C2CSendResult, 1)
	content, _ := BuildContent("runF4", 0, 1, 256)
	schedEvent(col, LogicalID("runF4", 0, 1))
	A.SendC2CAsync(2002, content, LogicalID("runF4", 0, 1), 2*time.Second, func(r C2CSendResult) { done <- r })
	r := waitResult(t, done, 3*time.Second)
	if r.Outcome != "confirmed" {
		t.Fatalf("应确认: %s", r.Outcome)
	}
	time.Sleep(300 * time.Millisecond)
	evs := dump()
	st, err := Reconcile(evs, DeliveryModel{Kind: "c2c", SenderUIDs: []uint64{2001}, C2CPeer: map[int]uint64{0: 2002}}, ReconOptions{MaxEvents: 1000000})
	if err != nil {
		t.Fatal(err)
	}
	if st.Confirmed != 1 {
		t.Fatalf("唯一确认 1（重复确认不得增大确认集合）：confirmed=%d", st.Confirmed)
	}
	// 重复服务端 ACK 在客户端表现为 unmatched 观测（在途已解析，CAS 拒绝二次确认）
	unmatched := 0
	for _, ev := range evs {
		if ev.T == EvUnmatchedAck {
			unmatched++
		}
	}
	if unmatched != 1 {
		t.Fatalf("重复服务端 ACK 应可观察（unmatched=1），得到 %d", unmatched)
	}
	if st.UniqueReceived != 1 || st.DuplicateEvents != 1 {
		t.Fatalf("唯一接收 1 + 重复事件 1：unique=%d dup=%d", st.UniqueReceived, st.DuplicateEvents)
	}
	// 重复推送也要回送达 ACK：2 条 dack（同 msgId）
	dackCount := 0
	for _, ev := range evs {
		if ev.T == EvDeliveryAck {
			dackCount++
		}
	}
	if dackCount != 2 {
		t.Fatalf("重复推送应再次回 ACK（共 2 条 dack），得到 %d", dackCount)
	}
}

// F6：群发送等待成功响应；随后超时+迟到响应演练——迟到不误确认、退役后不再派发。
func TestF6GroupLateResponse(t *testing.T) {
	f := startFakeIMServer(t, func(up fakeUplink, send func(pb.MsgType, int32, []byte)) {})
	el, _ := NewEventLog(t.TempDir(), EventLogOptions{ChanSize: 1024, ShardLines: 100000})
	col := NewCollector(el, 1<<16)
	c, err := NewWSClient(f.host, 2001, "tok", nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(c.Close)
	c.SetSink(col)

	// ① 成功路径：等待 type=7 code=1
	f.setScript(func(up fakeUplink, send func(pb.MsgType, int32, []byte)) {
		if up.Type == pb.MsgType_GROUP_SEND {
			send(pb.MsgType_GROUP_SEND, 1, nil)
		}
	})
	done := make(chan GroupSendResult, 2)
	c.SendGroupAsync(9001, "m1", "runF6:0:1", 2*time.Second, func(r GroupSendResult) { done <- r })
	if r := waitResult(t, done, 2*time.Second); r.Outcome != "confirmed" {
		t.Fatalf("① 应确认: %s", r.Outcome)
	}

	// ② 超时演练：不响应 → 超时退役
	f.setScript(nil)
	c.SendGroupAsync(9001, "m2", "runF6:0:2", 150*time.Millisecond, func(r GroupSendResult) { done <- r })
	if r := waitResult(t, done, 2*time.Second); r.Outcome != "timeout" {
		t.Fatalf("② 应超时: %s", r.Outcome)
	}
	if !c.GroupRetired() {
		t.Fatal("② 超时后应退役")
	}
	// 迟到 type=7 code=1：只计 stray，不得确认任何消息
	f.send(pb.MsgType_GROUP_SEND, 1, nil)
	time.Sleep(200 * time.Millisecond)

	// ③ 退役连接再发：直接 retired，不允许迟到响应错配下一条
	c.SendGroupAsync(9001, "m3", "runF6:0:3", 500*time.Millisecond, func(r GroupSendResult) { done <- r })
	if r := waitResult(t, done, 2*time.Second); r.Outcome != "retired" {
		t.Fatalf("③ 退役连接应拒绝新发送: %s", r.Outcome)
	}
	_ = col.Close()
	var confirms, strays int
	if err := ReplayEvents(el.Dir(), func(ev Event) error {
		switch ev.T {
		case EvConfirm:
			confirms++
		case EvStrayResp:
			strays++
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if confirms != 1 {
		t.Fatalf("只应有第 1 条确认（迟到响应不得误确认），得到 %d", confirms)
	}
	if strays != 1 {
		t.Fatalf("迟到响应应计 1 条 stray，得到 %d", strays)
	}
}

// F7：连接中途断开——在线计数反映实际连接；本用例在 runner 层（TestRunnerAbnormalDropFailsOnline
// 与 TestRunnerSigtermAborted）已覆盖，这里补事件级断言：closed_abnormal 记录、无伪造在线。
func TestF7ConnDropEvents(t *testing.T) {
	fc := newFakeCluster(t, nil)
	col, dump := fcaseCollector(t)
	c := dialFcase(t, fc, 2001, col)
	time.Sleep(100 * time.Millisecond)
	fc.dropUID(2001)
	deadline := time.After(3 * time.Second)
	for {
		select {
		case <-c.Done():
		case <-deadline:
			t.Fatal("断开后 Done 应关闭")
		}
		break
	}
	evs := dump()
	abnormal := 0
	for _, ev := range evs {
		if ev.T == EvConn && ev.Detail == "closed_abnormal" {
			abnormal++
		}
	}
	if abnormal != 1 {
		t.Fatalf("应记录 1 条 closed_abnormal（在线计数据此递减），得到 %d", abnormal)
	}
}

func uidSlice(in []int64) []uint64 {
	out := make([]uint64, len(in))
	for i, v := range in {
		out[i] = uint64(v)
	}
	return out
}
