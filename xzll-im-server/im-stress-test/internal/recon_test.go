package internal

import (
	"fmt"
	"testing"
)

// R01-5/R04：outcome 判定全量规则；对账按唯一逻辑消息归并（重复事件另计不掩盖）；
// 未核清禁止 PASS；顺序无关（含确认先于发起）；稳态 cohort 与送达截止；
// Started/WireWritten 分离；按时率分母=已确认预期集合 E；乱序回退为观察项。

// 造一个小型 m1 样本：2 发送者互发（c2c 相邻对），全链路健康。
func healthyC2CEvents() []Event {
	var evs []Event
	base := int64(1000000)
	for k, snd := range []int{0, 1} {
		lid := LogicalID("runT", snd, 1)
		to := uint64(2002)
		if snd == 1 {
			to = 2001
		}
		evs = append(evs,
			Event{T: EvSched, TS: base + int64(k), Logical: lid},
			Event{T: EvStart, TS: base + int64(k) + 1, Logical: lid, Sender: uint64(2001 + snd), Recipient: to, FrameBytes: 320},
			Event{T: EvWire, TS: base + int64(k) + 2, Logical: lid, FrameBytes: 320, Kind: "c2c"},
			Event{T: EvConfirm, TS: base + int64(k) + 30, Logical: lid, ServerMsgID: uint64(9000 + k)},
			Event{T: EvPush, TS: base + int64(k) + 60, Logical: lid, Sender: uint64(2001 + snd), Recipient: to, ServerMsgID: uint64(9000 + k)},
			Event{T: EvDeliveryAck, TS: base + int64(k) + 61, MsgID: uint64(9000 + k)},
		)
	}
	return evs
}

func c2CModel() DeliveryModel {
	return DeliveryModel{
		Kind:       "c2c",
		SenderUIDs: []uint64{2001, 2002},
		C2CPeer:    map[int]uint64{0: 2002, 1: 2001},
	}
}

func defaultSLO() SloThresholds {
	return DefaultSLO()
}

func judgeC2C(t *testing.T, evs []Event) (string, []string, *ReconStats) {
	t.Helper()
	stats, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 100000})
	if err != nil {
		t.Fatalf("对账失败: %v", err)
	}
	in := JudgeInput{
		Scenario: "m1", StopReason: StopCompleted, Stats: stats,
		Conn:     ConnectionStats{LoginAttempts: 2, LoginOK: 2, HandshakeAttempts: 2, HandshakeOK: 2, TargetOnline: 2, SteadyMinOnline: 2},
		SLO:      defaultSLO(), CleanupOK: true, Model: c2CModel(),
	}
	oc, v := JudgeOutcome(in)
	return oc, v, stats
}

// 1. 健康样本 → PASS
func TestJudgeHealthyC2CPass(t *testing.T) {
	oc, v, st := judgeC2C(t, healthyC2CEvents())
	if oc != OutcomePass {
		t.Fatalf("健康样本应 PASS，得到 %s（违规 %v）", oc, v)
	}
	if st.Scheduled != 2 || st.Started != 2 || st.WireWritten != 2 || st.Confirmed != 2 {
		t.Fatalf("计数不符: %+v", st)
	}
	if st.Unsettled != 0 {
		t.Fatalf("健康样本不应有未核清: %d", st.Unsettled)
	}
}

// 2. 丢失一条接收 → FAIL + 缺失清单包含该项
func TestJudgeMissingDeliveryFails(t *testing.T) {
	evs := healthyC2CEvents()
	var filtered []Event
	for _, e := range evs {
		if e.T == EvPush && e.Logical == LogicalID("runT", 1, 1) {
			continue
		}
		filtered = append(filtered, e)
	}
	oc, v, st := judgeC2C(t, filtered)
	if oc != OutcomeFail {
		t.Fatalf("缺失一条接收应 FAIL，得到 %s %v", oc, v)
	}
	if st.MissingCount != 1 || len(st.MissingSamples) != 1 || st.MissingSamples[0].Logical != LogicalID("runT", 1, 1) {
		t.Fatalf("缺失清单不符: %+v", st.MissingSamples)
	}
	if !containsViolation(v, "final_missing") {
		t.Fatalf("应含 final_missing 违规: %v", v)
	}
}

// 3. 重复一条推送 → 唯一接收不增、重复计数、dup 率超限 FAIL
func TestJudgeDuplicateDeliveryFails(t *testing.T) {
	evs := healthyC2CEvents()
	evs = append(evs, Event{T: EvPush, TS: 1000100, Logical: LogicalID("runT", 0, 1), Sender: 2001, Recipient: 2002, ServerMsgID: 9000})
	oc, v, st := judgeC2C(t, evs)
	if st.UniqueReceived != 2 {
		t.Fatalf("重复推送不得增大唯一接收集合: %d", st.UniqueReceived)
	}
	if st.DuplicateEvents != 1 || st.RawDupRate <= 0 {
		t.Fatalf("重复事件应计数: dup=%d rate=%f", st.DuplicateEvents, st.RawDupRate)
	}
	if oc != OutcomeFail || !containsViolation(v, "raw_dup_rate") {
		t.Fatalf("重复率超限应 FAIL(raw_dup_rate)，得到 %s %v", oc, v)
	}
}

// 4. 事件顺序无关：推送/确认先于发起 → 结果一致且不丢延迟样本（R04-3）
func TestReconOrderIndependent(t *testing.T) {
	ordered := healthyC2CEvents()
	// 重排：全部终态与推送事件移到最前（确认先于 start 的极端序）
	reordered := []Event{}
	for _, e := range ordered {
		if e.T == EvPush || e.T == EvDeliveryAck || e.T == EvConfirm || e.T == EvWire {
			continue
		}
		reordered = append(reordered, e)
	}
	for _, e := range ordered {
		if e.T == EvPush || e.T == EvDeliveryAck || e.T == EvConfirm || e.T == EvWire {
			reordered = append(reordered, e)
		}
	}
	st1, err := Reconcile(ordered, c2CModel(), ReconOptions{MaxEvents: 100000})
	if err != nil {
		t.Fatal(err)
	}
	st2, err := Reconcile(reordered, c2CModel(), ReconOptions{MaxEvents: 100000})
	if err != nil {
		t.Fatal(err)
	}
	if st1.UniqueReceived != st2.UniqueReceived || st1.Confirmed != st2.Confirmed ||
		st1.MissingCount != st2.MissingCount || derefPct(st1.AckP99Ms) != derefPct(st2.AckP99Ms) ||
		st1.Unsettled != st2.Unsettled {
		t.Fatalf("对账必须顺序无关: 有序=%+v 乱序=%+v", st1, st2)
	}
	if st2.AckP99Ms == nil || st1.AckP99Ms == nil || *st1.AckP99Ms <= 0 {
		t.Fatalf("确认先于发起回放时 ACK 延迟仍须计算（R04-3）: %v", st2.AckP99Ms)
	}
}

// R04-3 专项：真实 500ms 确认延迟排在 start 事件之前，仍须识别超标
func TestReconConfirmBeforeStartLatency(t *testing.T) {
	base := int64(2000000)
	lid := LogicalID("runT", 0, 1)
	evs := []Event{
		Event{T: EvSched, TS: base, Logical: lid},
		Event{T: EvConfirm, TS: base + 500, Logical: lid}, // 先于 start 回放
		Event{T: EvStart, TS: base + 5, Logical: lid, Sender: 2001, Recipient: 2002},
		Event{T: EvWire, TS: base + 6, Logical: lid},
		Event{T: EvPush, TS: base + 40, Logical: lid, Sender: 2001, Recipient: 2002},
	}
	st, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 100000})
	if err != nil {
		t.Fatal(err)
	}
	if st.AckP99Ms == nil || *st.AckP99Ms != 495 { // start=base+5 → confirm=base+500
		t.Fatalf("ACK 延迟应为 start→confirm 495ms（先归并时刻再计算），得到 %v", st.AckP99Ms)
	}
	oc, v, _ := judgeC2C(t, evs)
	if oc != OutcomeFail || !containsViolation(v, "ack_latency_p99") {
		t.Fatalf("500ms 确认延迟须被识别超标（R04-3），得到 %s %v", oc, v)
	}
}

// R04-1：重复确认不能掩盖另一条未确认——按唯一逻辑消息归并
func TestReconDuplicateConfirmDoesNotMask(t *testing.T) {
	base := int64(3000000)
	lid1 := LogicalID("runT", 0, 1)
	lid2 := LogicalID("runT", 1, 1)
	evs := []Event{
		// 消息1：sched/start/wire + 确认两次 + 送达
		Event{T: EvSched, TS: base, Logical: lid1},
		Event{T: EvStart, TS: base + 1, Logical: lid1, Sender: 2001, Recipient: 2002},
		Event{T: EvWire, TS: base + 2, Logical: lid1},
		Event{T: EvConfirm, TS: base + 30, Logical: lid1},
		Event{T: EvConfirm, TS: base + 35, Logical: lid1}, // 重复确认
		Event{T: EvPush, TS: base + 60, Logical: lid1, Sender: 2001, Recipient: 2002},
		// 消息2：sched/start/wire 后没有任何终态
		Event{T: EvSched, TS: base + 100, Logical: lid2},
		Event{T: EvStart, TS: base + 101, Logical: lid2, Sender: 2002, Recipient: 2001},
		Event{T: EvWire, TS: base + 102, Logical: lid2},
	}
	oc, v, st := judgeC2C(t, evs)
	if st.Confirmed != 1 {
		t.Fatalf("确认数应按唯一逻辑消息=1（重复另计），得到 %d", st.Confirmed)
	}
	if st.DuplicateConfirms != 1 {
		t.Fatalf("重复确认应另计 1，得到 %d", st.DuplicateConfirms)
	}
	if st.Unsettled != 1 {
		t.Fatalf("消息2 无终态应计未核清 1，得到 %d", st.Unsettled)
	}
	if oc != OutcomeInconclusive || !containsViolation(v, "started_unsettled") {
		t.Fatalf("重复确认不得掩盖未核清（R04-1/R04-2），得到 %s %v", oc, v)
	}
}

// R04-2：999+1 型反例——确认率达标但存在未核清 → INCONCLUSIVE
func TestJudgeUnsettledBlocksPass(t *testing.T) {
	base := int64(4000000)
	var evs []Event
	// 2 条发起：1 条确认+送达，1 条超时；SLO 确认率阈放宽到 0.4 使率检查通过
	lid1 := LogicalID("runT", 0, 1)
	lid2 := LogicalID("runT", 1, 1)
	evs = append(evs,
		Event{T: EvSched, TS: base, Logical: lid1},
		Event{T: EvStart, TS: base + 1, Logical: lid1, Sender: 2001, Recipient: 2002},
		Event{T: EvWire, TS: base + 2, Logical: lid1},
		Event{T: EvConfirm, TS: base + 30, Logical: lid1},
		Event{T: EvPush, TS: base + 60, Logical: lid1, Sender: 2001, Recipient: 2002},
		Event{T: EvSched, TS: base + 100, Logical: lid2},
		Event{T: EvStart, TS: base + 101, Logical: lid2, Sender: 2002, Recipient: 2001},
		Event{T: EvWire, TS: base + 102, Logical: lid2},
		Event{T: EvTimeout, TS: base + 1100, Logical: lid2}, // 超时≠确定未受理
	)
	st, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 100000})
	if err != nil {
		t.Fatal(err)
	}
	slo := defaultSLO()
	slo.ConfirmRateMin = 0.4 // 使 0.5 的确认率通过率检查，隔离"未核清"独立生效
	in := JudgeInput{Scenario: "m1", StopReason: StopCompleted, Stats: st,
		Conn: ConnectionStats{LoginAttempts: 2, LoginOK: 2, HandshakeAttempts: 2, HandshakeOK: 2, TargetOnline: 2, SteadyMinOnline: 2},
		SLO: slo, CleanupOK: true, Model: c2CModel()}
	oc, v := JudgeOutcome(in)
	if oc != OutcomeInconclusive || !containsViolation(v, "started_unsettled") {
		t.Fatalf("未核清禁止可靠性 PASS（R04-2），得到 %s %v", oc, v)
	}
}

// 5. 受理 UNKNOWN 未核清 → INCONCLUSIVE
func TestJudgeUnknownIsInconclusive(t *testing.T) {
	evs := healthyC2CEvents()
	evs = append(evs, Event{T: EvUnknown, TS: 1000200, Logical: LogicalID("runT", 0, 2), Code: -2})
	oc, v, _ := judgeC2C(t, evs)
	if oc != OutcomeInconclusive || !containsViolation(v, "started_unsettled") {
		t.Fatalf("未核清 UNKNOWN 应 INCONCLUSIVE，得到 %s %v", oc, v)
	}
}

// 6. 确认延迟 P99 超限 → FAIL
func TestJudgeAckLatencyBreach(t *testing.T) {
	evs := healthyC2CEvents()
	for i := range evs {
		if evs[i].T == EvConfirm {
			evs[i].TS += 500
		}
	}
	oc, v, st := judgeC2C(t, evs)
	if oc != OutcomeFail || !containsViolation(v, "ack_latency_p99") {
		t.Fatalf("确认延迟 P99 超限应 FAIL，得到 %s %v（p99=%v）", oc, v, st.AckP99Ms)
	}
}

// 7. 送达 P95/P99 超限 → FAIL
func TestJudgeDeliveryLatencyBreach(t *testing.T) {
	evs := healthyC2CEvents()
	for i := range evs {
		if evs[i].T == EvPush {
			evs[i].TS += 600
		}
	}
	oc, v, st := judgeC2C(t, evs)
	if oc != OutcomeFail || !containsViolation(v, "delivery_p99") {
		t.Fatalf("送达 P99 超限应 FAIL，得到 %s %v（p99=%v）", oc, v, st.DeliveryP99Ms)
	}
}

// 8. 2 秒按时率超限 → FAIL
func TestJudgeOnTimeBreach(t *testing.T) {
	evs := healthyC2CEvents()
	evs[4].TS += 3000 // 第一条 push 延后 3s（下标 4 = msg1 的 push）
	oc, v, _ := judgeC2C(t, evs)
	if oc != OutcomeFail || !containsViolation(v, "on_time_rate") {
		t.Fatalf("按时率超限应 FAIL(on_time_rate)，得到 %s %v", oc, v)
	}
}

// R04-7：按时率分母严格用 E——未确认消息的接收不能稀释/抬高按时率
func TestReconOnTimeDenominatorFromE(t *testing.T) {
	base := int64(5000000)
	lid1 := LogicalID("runT", 0, 1) // 确认 + 按时送达
	lid2 := LogicalID("runT", 1, 1) // 发起但未确认 + 也收到了推送
	evs := []Event{
		Event{T: EvSched, TS: base, Logical: lid1},
		Event{T: EvStart, TS: base + 1, Logical: lid1, Sender: 2001, Recipient: 2002},
		Event{T: EvConfirm, TS: base + 30, Logical: lid1},
		Event{T: EvPush, TS: base + 60, Logical: lid1, Sender: 2001, Recipient: 2002},
		Event{T: EvSched, TS: base + 100, Logical: lid2},
		Event{T: EvStart, TS: base + 101, Logical: lid2, Sender: 2002, Recipient: 2001},
		Event{T: EvPush, TS: base + 160, Logical: lid2, Sender: 2002, Recipient: 2001}, // 未确认也收到
	}
	st, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 100000})
	if err != nil {
		t.Fatal(err)
	}
	if st.ExpectedTotal != 1 {
		t.Fatalf("E 只含已确认消息预期项=1，得到 %d", st.ExpectedTotal)
	}
	if st.OnTime2s != 1 || st.OnTimeRate != 1.0 {
		// |E|=1 且该项按时 → 1.0；若分母混入未确认接收会变成 2/2
		t.Fatalf("按时率应按 E 计 1/1=1.0，得到 D2=%d rate=%f", st.OnTime2s, st.OnTimeRate)
	}
	if st.ReceivedUnconfirmedUnique != 1 {
		t.Fatalf("未确认消息的接收应另列证据=1，得到 %d", st.ReceivedUnconfirmedUnique)
	}
}

// R04-6：Started 与 WireWritten 分离——发起 2 条、仅 1 条写出成功
func TestReconWireSeparateFromStart(t *testing.T) {
	base := int64(6000000)
	lid1 := LogicalID("runT", 0, 1)
	lid2 := LogicalID("runT", 1, 1)
	evs := []Event{
		Event{T: EvSched, TS: base, Logical: lid1},
		Event{T: EvStart, TS: base + 1, Logical: lid1, Sender: 2001, Recipient: 2002},
		Event{T: EvWire, TS: base + 2, Logical: lid1},
		Event{T: EvConfirm, TS: base + 30, Logical: lid1},
		Event{T: EvPush, TS: base + 60, Logical: lid1, Sender: 2001, Recipient: 2002},
		Event{T: EvSched, TS: base + 100, Logical: lid2},
		Event{T: EvStart, TS: base + 101, Logical: lid2, Sender: 2002, Recipient: 2001},
		Event{T: EvWriteFail, TS: base + 102, Logical: lid2}, // 已发起未写出
	}
	st, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 100000})
	if err != nil {
		t.Fatal(err)
	}
	if st.Started != 2 || st.WireWritten != 1 {
		t.Fatalf("Started=2 WireWritten=1（R04-6 分离），得到 %d/%d", st.Started, st.WireWritten)
	}
}

// R04-5：稳态 cohort——预热消息不得稀释稳态超标
func TestReconSteadyCohortExcludesWarmup(t *testing.T) {
	base := int64(7000000)
	steadyStart := base + 100000
	var evs []Event
	// 预热：2000 条全部按时送达（若混入分母会把按时率稀释到 99.95% 通过）
	for i := 0; i < 2000; i++ {
		lid := LogicalID("runT", 0, 100+i)
		evs = append(evs,
			Event{T: EvSched, TS: base + int64(i), Logical: lid},
			Event{T: EvStart, TS: base + int64(i) + 1, Logical: lid, Sender: 2001, Recipient: 2002},
			Event{T: EvWire, TS: base + int64(i) + 2, Logical: lid},
			Event{T: EvConfirm, TS: base + int64(i) + 10, Logical: lid},
			Event{T: EvPush, TS: base + int64(i) + 20, Logical: lid, Sender: 2001, Recipient: 2002},
		)
	}
	// 稳态：1 条 3s 才到（超 2s 按时期限）
	lidS := LogicalID("runT", 0, 9999)
	evs = append(evs,
		Event{T: EvSched, TS: steadyStart, Logical: lidS},
		Event{T: EvStart, TS: steadyStart + 1, Logical: lidS, Sender: 2001, Recipient: 2002},
		Event{T: EvWire, TS: steadyStart + 2, Logical: lidS},
		Event{T: EvConfirm, TS: steadyStart + 10, Logical: lidS},
		Event{T: EvPush, TS: steadyStart + 3000, Logical: lidS, Sender: 2001, Recipient: 2002},
	)
	st, err := Reconcile(evs, c2CModel(), ReconOptions{
		MaxEvents: 100000, SteadyStartMs: steadyStart, SteadyEndMs: steadyStart + 10000, DeliveryDeadlineMs: steadyStart + 60000,
	})
	if err != nil {
		t.Fatal(err)
	}
	if st.ExpectedTotal != 1 {
		t.Fatalf("cohort 应只含稳态 1 条，得到 E=%d", st.ExpectedTotal)
	}
	if st.OnTime2s != 0 || st.OnTimeRate != 0 {
		t.Fatalf("稳态消息 3s 到达应按时率 0（预热不得稀释），得到 %d/%f", st.OnTime2s, st.OnTimeRate)
	}
}

// R04-5：送达截止——drain 截止后才到的推送不能消除 Missing，另计晚到
func TestReconDeadlineBlocksMissingClear(t *testing.T) {
	base := int64(8000000)
	lid := LogicalID("runT", 0, 1)
	evs := []Event{
		Event{T: EvSched, TS: base, Logical: lid},
		Event{T: EvStart, TS: base + 1, Logical: lid, Sender: 2001, Recipient: 2002},
		Event{T: EvWire, TS: base + 2, Logical: lid},
		Event{T: EvConfirm, TS: base + 10, Logical: lid},
		// 推送在截止（base+60000）之后 5s 到
		Event{T: EvPush, TS: base + 65000, Logical: lid, Sender: 2001, Recipient: 2002},
	}
	st, err := Reconcile(evs, c2CModel(), ReconOptions{
		MaxEvents: 100000, SteadyStartMs: base, SteadyEndMs: base + 1000, DeliveryDeadlineMs: base + 60000,
	})
	if err != nil {
		t.Fatal(err)
	}
	if st.MissingCount != 1 {
		t.Fatalf("截止后到达不得消除 Missing（R04-5），得到 %d", st.MissingCount)
	}
	if st.LateDeliveries != 1 {
		t.Fatalf("应另计 1 条晚到送达，得到 %d", st.LateDeliveries)
	}
	if st.UniqueReceived < 1 {
		t.Fatalf("晚到推送仍是接收事实（观测计数），得到 %d", st.UniqueReceived)
	}
}

// R04-4：C1 输入缺失（TargetOnline=0）→ INCONCLUSIVE，不能零样本 PASS
func TestJudgeC1MissingConnectionInput(t *testing.T) {
	st, err := Reconcile(nil, DeliveryModel{Kind: "c1"}, ReconOptions{MaxEvents: 100})
	if err != nil {
		t.Fatal(err)
	}
	in := JudgeInput{Scenario: "c1", StopReason: StopCompleted, Stats: st,
		Conn: ConnectionStats{}, SLO: defaultSLO(), CleanupOK: true, Model: DeliveryModel{Kind: "c1"}}
	oc, v := JudgeOutcome(in)
	if oc != OutcomeInconclusive || !containsViolation(v, "missing_connection_input") {
		t.Fatalf("C1 缺连接输入应 INCONCLUSIVE（R04-4），得到 %s %v", oc, v)
	}
}

// R04-4：m1 确认了消息但模型缺对端 → INCONCLUSIVE
func TestJudgeIncompleteModel(t *testing.T) {
	evs := healthyC2CEvents()
	st, _ := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 100000})
	bad := DeliveryModel{Kind: "c2c", SenderUIDs: []uint64{2001, 2002}, C2CPeer: map[int]uint64{}} // 无对端
	in := JudgeInput{Scenario: "m1", StopReason: StopCompleted, Stats: st,
		Conn: ConnectionStats{LoginAttempts: 2, LoginOK: 2, HandshakeAttempts: 2, HandshakeOK: 2, TargetOnline: 2, SteadyMinOnline: 2},
		SLO: defaultSLO(), CleanupOK: true, Model: bad}
	oc, v := JudgeOutcome(in)
	if oc != OutcomeInconclusive || !containsViolation(v, "model_incomplete") {
		t.Fatalf("模型不完整应 INCONCLUSIVE（R04-4），得到 %s %v", oc, v)
	}
}

// R04-8：乱序回退观察项——同一 (发送者,接收人) 流 seq 1,3,2 → 1 次回退；流首条不入分母
func TestReconReorderObservation(t *testing.T) {
	base := int64(9000000)
	var evs []Event
	send := func(seq int, at int64) {
		lid := LogicalID("runT", 0, seq)
		evs = append(evs,
			Event{T: EvSched, TS: at, Logical: lid},
			Event{T: EvStart, TS: at + 1, Logical: lid, Sender: 2001, Recipient: 2002},
			Event{T: EvWire, TS: at + 2, Logical: lid},
			Event{T: EvConfirm, TS: at + 10, Logical: lid},
			Event{T: EvPush, TS: at + 20, Logical: lid, Sender: 2001, Recipient: 2002},
		)
	}
	send(1, base)        // 流首条（不入分母）
	send(3, base+100)    // 递增
	send(2, base+200)    // 回退：max=3 > 2
	st, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 100000})
	if err != nil {
		t.Fatal(err)
	}
	if st.ReorderEvents != 1 {
		t.Fatalf("应观察到 1 次首达序号回退，得到 %d", st.ReorderEvents)
	}
	if st.ReorderDenominator != 2 {
		t.Fatalf("分母=流内唯一消息 3 − 流首条 1 = 2，得到 %d", st.ReorderDenominator)
	}
}

// 9a. 整体发压不达标 → INVALID_GENERATOR
func TestJudgeGeneratorRatioOverall(t *testing.T) {
	evs := healthyC2CEvents()
	for k := 0; k < 50; k++ {
		lid := LogicalID("runT", k%2, 10+k)
		evs = append(evs, Event{T: EvSched, TS: 1001000 + int64(k), Logical: lid},
			Event{T: EvNotStarted, TS: 1001000 + int64(k), Logical: lid, Reason: "inflight_full"})
	}
	oc, v, _ := judgeC2C(t, evs)
	if oc != OutcomeInvalidGenerator || !containsViolation(v, "generator_ratio_overall") {
		t.Fatalf("整体发压不达标应 INVALID_GENERATOR，得到 %s %v", oc, v)
	}
}

// 9b. 窗口发压不达标 → INVALID_GENERATOR
func TestJudgeGeneratorRatioWindow(t *testing.T) {
	var evs []Event
	for k := 0; k < 100; k++ {
		lid := fmt.Sprintf("runT:0:%d", k+1)
		evs = append(evs, Event{T: EvSched, TS: 1000000 + int64(k*10), Logical: lid},
			Event{T: EvStart, TS: 1000000 + int64(k*10) + 1, Logical: lid, Sender: 2001, Recipient: 2002},
			Event{T: EvWire, TS: 1000000 + int64(k*10) + 2, Logical: lid})
	}
	for k := 0; k < 100; k++ {
		lid := fmt.Sprintf("runT:1:%d", k+1)
		ts := 1000000 + 10000 + int64(k*10)
		evs = append(evs, Event{T: EvSched, TS: ts, Logical: lid})
		if k < 50 {
			evs = append(evs, Event{T: EvStart, TS: ts + 1, Logical: lid, Sender: 2002, Recipient: 2001})
		} else {
			evs = append(evs, Event{T: EvNotStarted, TS: ts + 1, Logical: lid, Reason: "inflight_full"})
		}
	}
	st, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 100000})
	if err != nil {
		t.Fatal(err)
	}
	in := JudgeInput{Scenario: "m1", StopReason: StopCompleted, Stats: st,
		Conn: ConnectionStats{LoginAttempts: 2, LoginOK: 2, HandshakeAttempts: 2, HandshakeOK: 2, TargetOnline: 2, SteadyMinOnline: 2},
		SLO: defaultSLO(), CleanupOK: true, Model: c2CModel()}
	oc, v := JudgeOutcome(in)
	if oc != OutcomeInvalidGenerator || !containsViolation(v, "generator_ratio_window") {
		t.Fatalf("窗口发压不达标应 INVALID_GENERATOR，得到 %s %v", oc, v)
	}
}

// 9c. 调度延迟 P99 >100ms → INVALID_GENERATOR
func TestJudgeSchedDelayBreach(t *testing.T) {
	evs := healthyC2CEvents()
	evs[1].TS += 500 // start 比计划晚 500ms
	oc, v, _ := judgeC2C(t, evs)
	if oc != OutcomeInvalidGenerator || !containsViolation(v, "sched_delay_p99") {
		t.Fatalf("调度延迟超限应 INVALID_GENERATOR，得到 %s %v", oc, v)
	}
}

// 10. 事件溢出（证据不完整）→ INCONCLUSIVE
func TestJudgeEventsDroppedInconclusive(t *testing.T) {
	evs := healthyC2CEvents()
	st, _ := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 100000})
	in := JudgeInput{Scenario: "m1", StopReason: StopCompleted, Stats: st,
		Conn:          ConnectionStats{LoginAttempts: 2, LoginOK: 2, HandshakeAttempts: 2, HandshakeOK: 2, TargetOnline: 2, SteadyMinOnline: 2},
		SLO:           defaultSLO(), CleanupOK: true, EventsDropped: 3, Model: c2CModel()}
	oc, v := JudgeOutcome(in)
	if oc != OutcomeInconclusive || !containsViolation(v, "events_dropped") {
		t.Fatalf("事件溢出应 INCONCLUSIVE，得到 %s %v", oc, v)
	}
}

// 11. R01-6/R03-5：回放预算超限 → 显式错误（不得静默 OOM）
func TestReconcileBudgetExceeded(t *testing.T) {
	evs := healthyC2CEvents()
	_, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 3})
	if err != ErrBudgetExceeded {
		t.Fatalf("超预算应返回 ErrBudgetExceeded，得到 %v", err)
	}
}

// 12. SIGTERM 中止 → ABORTED（即使其他指标全好）
func TestJudgeAbortNeverPass(t *testing.T) {
	evs := healthyC2CEvents()
	st, _ := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 100000})
	in := JudgeInput{Scenario: "m1", StopReason: StopSigterm, Stats: st,
		Conn: ConnectionStats{LoginAttempts: 2, LoginOK: 2, HandshakeAttempts: 2, HandshakeOK: 2, TargetOnline: 2, SteadyMinOnline: 2},
		SLO:  defaultSLO(), CleanupOK: true, Model: c2CModel()}
	oc, _ := JudgeOutcome(in)
	if oc != OutcomeAborted {
		t.Fatalf("SIGTERM 中止必须 ABORTED，得到 %s", oc)
	}
}

// 13. C1：零消息样本 → 消息 SLO 显式 N/A；连接健康 → PASS；连接不达标 → FAIL
func TestJudgeC1ConnectionOnly(t *testing.T) {
	st, err := Reconcile(nil, DeliveryModel{Kind: "c1"}, ReconOptions{MaxEvents: 100})
	if err != nil {
		t.Fatal(err)
	}
	good := JudgeInput{Scenario: "c1", StopReason: StopCompleted, Stats: st,
		Conn:     ConnectionStats{LoginAttempts: 100, LoginOK: 100, HandshakeAttempts: 100, HandshakeOK: 100, TargetOnline: 100, SteadyMinOnline: 100},
		SLO:      defaultSLO(), CleanupOK: true, Model: DeliveryModel{Kind: "c1"}}
	oc, v := JudgeOutcome(good)
	if oc != OutcomePass {
		t.Fatalf("C1 连接健康应 PASS，得到 %s %v", oc, v)
	}
	bad := good
	bad.Conn = ConnectionStats{LoginAttempts: 100, LoginOK: 100, HandshakeAttempts: 100, HandshakeOK: 100, TargetOnline: 100, SteadyMinOnline: 99}
	oc2, v2 := JudgeOutcome(bad)
	if oc2 != OutcomeFail || !containsViolation(v2, "steady_online") {
		t.Fatalf("C1 在线量不达标应 FAIL(steady_online)，得到 %s %v", oc2, v2)
	}
}

// 14. 群回显与他人接收分列
func TestReconGroupEchoSeparation(t *testing.T) {
	members := make([]uint64, 4)
	for i := range members {
		members[i] = uint64(3000 + i)
	}
	model := DeliveryModel{Kind: "group", SenderUIDs: members[:1], GroupMembers: members}
	lid := LogicalID("runG", 0, 1)
	var evs []Event
	evs = append(evs, Event{T: EvSched, TS: 1000, Logical: lid},
		Event{T: EvStart, TS: 1001, Logical: lid, Sender: members[0]},
		Event{T: EvWire, TS: 1002, Logical: lid},
		Event{T: EvConfirm, TS: 1030, Logical: lid, ServerMsgID: 777})
	for _, m := range members {
		evs = append(evs, Event{T: EvPush, TS: 1060, Logical: lid, Sender: members[0], Recipient: m, ServerMsgID: 777, Echo: m == members[0]})
	}
	st, err := Reconcile(evs, model, ReconOptions{MaxEvents: 100000})
	if err != nil {
		t.Fatal(err)
	}
	if st.EchoCount != 1 || st.UniqueReceived != 3 {
		t.Fatalf("回显 1 + 他人唯一接收 3，得到 echo=%d unique=%d", st.EchoCount, st.UniqueReceived)
	}
	if st.ExpectedTotal != 4 || st.MissingCount != 0 {
		t.Fatalf("预期接收项应为 4（含回显），得到 %d 缺失 %d", st.ExpectedTotal, st.MissingCount)
	}
}

// 15. 清理失败 → FAIL
func TestJudgeCleanupFail(t *testing.T) {
	evs := healthyC2CEvents()
	st, _ := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 100000})
	in := JudgeInput{Scenario: "m1", StopReason: StopCompleted, Stats: st,
		Conn: ConnectionStats{LoginAttempts: 2, LoginOK: 2, HandshakeAttempts: 2, HandshakeOK: 2, TargetOnline: 2, SteadyMinOnline: 2},
		SLO:  defaultSLO(), CleanupOK: false, Model: c2CModel()}
	oc, v := JudgeOutcome(in)
	if oc != OutcomeFail || !containsViolation(v, "cleanup") {
		t.Fatalf("清理未完成应 FAIL(cleanup)，得到 %s %v", oc, v)
	}
}

// 16. 意外接收人单列
func TestJudgeUnexpectedRecipient(t *testing.T) {
	evs := healthyC2CEvents()
	evs = append(evs, Event{T: EvPush, TS: 1000080, Logical: LogicalID("runT", 0, 1), Sender: 2001, Recipient: 9999, ServerMsgID: 9000})
	oc, v, st := judgeC2C(t, evs)
	if st.UnexpectedRecipients != 1 {
		t.Fatalf("意外接收人应单列 1，得到 %d", st.UnexpectedRecipients)
	}
	if oc != OutcomeFail || !containsViolation(v, "unexpected_recipient") {
		t.Fatalf("意外接收人应 FAIL(unexpected_recipient)，得到 %s %v", oc, v)
	}
}

// 17. 确认率不足（用明确拒绝构造，无未核清干扰）→ FAIL
func TestJudgeConfirmRateBreach(t *testing.T) {
	base := int64(11000000)
	lid1 := LogicalID("runT", 0, 1)
	lid2 := LogicalID("runT", 1, 1)
	evs := []Event{
		Event{T: EvSched, TS: base, Logical: lid1},
		Event{T: EvStart, TS: base + 1, Logical: lid1, Sender: 2001, Recipient: 2002},
		Event{T: EvWire, TS: base + 2, Logical: lid1},
		Event{T: EvConfirm, TS: base + 30, Logical: lid1},
		Event{T: EvPush, TS: base + 60, Logical: lid1, Sender: 2001, Recipient: 2002},
		Event{T: EvSched, TS: base + 100, Logical: lid2},
		Event{T: EvStart, TS: base + 101, Logical: lid2, Sender: 2002, Recipient: 2001},
		Event{T: EvWire, TS: base + 102, Logical: lid2},
		Event{T: EvReject, TS: base + 130, Logical: lid2, Code: -1}, // 明确拒绝=确定终态
	}
	oc, v, st := judgeC2C(t, evs)
	if st.ConfirmRate >= 0.999 {
		t.Fatalf("确认率应低于 0.999: %f", st.ConfirmRate)
	}
	if oc != OutcomeFail || !containsViolation(v, "confirm_rate") {
		t.Fatalf("确认率不足应 FAIL(confirm_rate)，得到 %s %v", oc, v)
	}
}

func containsViolation(vs []string, key string) bool {
	for _, v := range vs {
		if v == key {
			return true
		}
	}
	return false
}

// derefPct 分位数指针安全取值（nil → -1；仅测试比较用）。
func derefPct(p *float64) float64 {
	if p == nil {
		return -1
	}
	return *p
}

// 分位数：手工样本排序计算
func TestPercentileFromSamples(t *testing.T) {
	samples := []float64{5, 1, 9, 3, 7}
	p50 := Percentile(samples, 0.50)
	p95 := Percentile(samples, 0.95)
	if p50 != 5 {
		t.Fatalf("P50 应 5，得到 %f", p50)
	}
	if p95 != 9 {
		t.Fatalf("P95 应 9（最近邻秩），得到 %f", p95)
	}
	var none []float64
	if _, ok := PercentileOK(none, 0.5); ok {
		t.Fatal("零样本应无分位数（ok=false），不得以 0 冒充")
	}
}
