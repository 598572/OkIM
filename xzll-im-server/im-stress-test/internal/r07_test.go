package internal

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

// R07 首轮 CCB 返工回归：阶段时钟、稳态 cohort 验收、乱序确定性、preflight 预算。

// ---- R07-1：阶段时钟真实等待（调度结束不替代 warmup/steady 时钟） ----

// C1 无消息计划：必须完整经历 warmup+steady，且有实际时间下界。
func TestRunnerPhaseClockC1FullDuration(t *testing.T) {
	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "c1", 4)
	prof.Warmup = 500 * time.Millisecond
	prof.Steady = 1 * time.Second
	prof.Drain = 100 * time.Millisecond
	prof.AccountsFile = writeAccounts(t, 4)
	rep, err := RunScenario(context.Background(), prof, "run-c1-phase", fakeLoginDeps(fc), nil)
	if err != nil {
		t.Fatal(err)
	}
	d := rep.PhaseTimes["load_end"] - rep.PhaseTimes["load_start"]
	if d < prof.Warmup.Milliseconds()+prof.Steady.Milliseconds() {
		t.Fatalf("C1 必须完整经历 warmup+steady=%dms，实际 load 阶段 %dms（调度器空计划提前结束）",
			prof.Warmup.Milliseconds()+prof.Steady.Milliseconds(), d)
	}
	if rep.Outcome != OutcomePass {
		t.Fatalf("健康假集群 C1 应 PASS，得到 %s %v", rep.Outcome, rep.Violations)
	}
}

// C1 稳态中途掉线：整个稳态监测在线量，掉线必须反映到 SteadyMinOnline 并 FAIL。
func TestRunnerPhaseClockC1SteadyDropDetected(t *testing.T) {
	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "c1", 4)
	prof.Warmup = 400 * time.Millisecond
	prof.Steady = 1200 * time.Millisecond
	prof.Drain = 100 * time.Millisecond
	prof.AccountsFile = writeAccounts(t, 4)
	go func() {
		time.Sleep(700 * time.Millisecond) // 落在稳态窗口 [~430ms, ~1630ms] 中段
		fc.dropUID(2001)
	}()
	rep, err := RunScenario(context.Background(), prof, "run-c1-drop", fakeLoginDeps(fc), nil)
	if err != nil {
		t.Fatal(err)
	}
	if rep.Conn.SteadyMinOnline >= 4 {
		t.Fatalf("稳态中途掉线必须被监测到（SteadyMinOnline=%d 应 <4）", rep.Conn.SteadyMinOnline)
	}
	if rep.Outcome == OutcomePass {
		t.Fatalf("稳态在线受损不得 PASS: steadyMin=%d", rep.Conn.SteadyMinOnline)
	}
	if !containsViolation(rep.Violations, "steady_online") {
		t.Fatalf("应含 steady_online 违规: %v", rep.Violations)
	}
}

// M1：最后一条计划消息到点（967ms）早于稳态终点（1000ms），不得提前结束稳态。
func TestRunnerPhaseClockM1NotShortcutByLastPlan(t *testing.T) {
	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "m1", 2)
	prof.Warmup = 600 * time.Millisecond
	prof.Steady = 400 * time.Millisecond
	prof.Drain = 100 * time.Millisecond
	prof.MessageRatePerSec = 3 // 计划 2 条：633ms、967ms，最后一条早于 warmup+steady=1000ms
	prof.AccountsFile = writeAccounts(t, 2)
	rep, err := RunScenario(context.Background(), prof, "run-m1-phase", fakeLoginDeps(fc), nil)
	if err != nil {
		t.Fatal(err)
	}
	d := rep.PhaseTimes["load_end"] - rep.PhaseTimes["load_start"]
	if d < prof.Warmup.Milliseconds()+prof.Steady.Milliseconds() {
		t.Fatalf("M1 稳态必须走满 %dms，实际 %dms（最后一条计划提前结束了稳态）",
			prof.Warmup.Milliseconds()+prof.Steady.Milliseconds(), d)
	}
	if rep.Outcome != OutcomePass {
		t.Fatalf("健康假集群 M1 应 PASS，得到 %s %v", rep.Outcome, rep.Violations)
	}
}

// G1：同样不得靠最后一条计划提前结束稳态。
func TestRunnerPhaseClockG1NotShortcutByLastPlan(t *testing.T) {
	members := []int64{3001, 3002, 3003, 3004}
	fc := newFakeCluster(t, members)
	prof := testProfile(t, "g1", 4)
	prof.Warmup = 600 * time.Millisecond
	prof.Steady = 400 * time.Millisecond
	prof.Drain = 100 * time.Millisecond
	prof.MessageRatePerSec = 7 // 计划 4 条：414/586/729/871ms，最后一条早于 1000ms
	prof.AccountsFile = writeAccounts(t, 4)
	prof.groupMembers = []uint64{3001, 3002, 3003, 3004}
	rep, err := RunScenario(context.Background(), prof, "run-g1-phase", fakeLoginDeps(fc, 3000), nil)
	if err != nil {
		t.Fatal(err)
	}
	d := rep.PhaseTimes["load_end"] - rep.PhaseTimes["load_start"]
	if d < prof.Warmup.Milliseconds()+prof.Steady.Milliseconds() {
		t.Fatalf("G1 稳态必须走满 %dms，实际 %dms", prof.Warmup.Milliseconds()+prof.Steady.Milliseconds(), d)
	}
	if rep.Outcome != OutcomePass {
		t.Fatalf("健康假集群 G1 应 PASS，得到 %s %v", rep.Outcome, rep.Violations)
	}
}

// ---- R07-6：验收比例只用稳态 cohort，预热不得稀释 ----

// 批量造健康 c2c 消息事件（sched/start/wire/confirm/push）。
func healthyMsgEvents(evs *[]Event, lid string, at int64, sender, recipient uint64, confirmed bool) {
	*evs = append(*evs,
		Event{T: EvSched, TS: at, Logical: lid},
		Event{T: EvStart, TS: at + 1, Logical: lid, Sender: sender, Recipient: recipient},
		Event{T: EvWire, TS: at + 2, Logical: lid},
	)
	if confirmed {
		*evs = append(*evs,
			Event{T: EvConfirm, TS: at + 10, Logical: lid},
			Event{T: EvPush, TS: at + 20, Logical: lid, Sender: sender, Recipient: recipient},
		)
	}
}

func steadyJudgeInput(st *ReconStats, slo SloThresholds) JudgeInput {
	return JudgeInput{Scenario: "m1", StopReason: StopCompleted, Stats: st,
		Conn: ConnectionStats{LoginAttempts: 2, LoginOK: 2, HandshakeAttempts: 2, HandshakeOK: 2,
			TargetOnline: 2, SteadyMinOnline: 2},
		SLO: slo, CleanupOK: true, Model: c2CModel()}
}

// 反例：预热 2000 条全发起，稳态 100 条仅 98 条发起（两个窗口各 49/50=0.98 均不低于窗口阈值），
// 混合全程 2098/2100=0.999 通过整体检查——但稳态发起率 0.98<0.99 必须 INVALID_GENERATOR。
func TestJudgeWarmupCannotDiluteSteadyGeneratorRatio(t *testing.T) {
	base := int64(20_000_000)
	steadyStart := base + 20_000
	steadyEnd := steadyStart + 20_000
	var evs []Event
	for k := 1; k <= 2000; k++ { // 预热：全部健康
		healthyMsgEvents(&evs, LogicalID("runT", 0, k), base+int64(k), 2001, 2002, true)
	}
	// 稳态两个 10s 窗口各 50 条计划、各 49 条发起（每窗 0.98 不触窗口阈值；整体 98/100=0.98）
	for w := 0; w < 2; w++ {
		for k := 1; k <= 50; k++ {
			lid := LogicalID("runT", 1, 10000+w*100+k)
			at := steadyStart + int64(w)*10000 + int64(k)*10
			if k <= 49 {
				healthyMsgEvents(&evs, lid, at, 2002, 2001, true)
			} else {
				evs = append(evs,
					Event{T: EvSched, TS: at, Logical: lid},
					Event{T: EvNotStarted, TS: at + 1, Logical: lid, Reason: "inflight_full"},
				)
			}
		}
	}
	st, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 1_000_000,
		SteadyStartMs: steadyStart, SteadyEndMs: steadyEnd, DeliveryDeadlineMs: steadyEnd + 60_000})
	if err != nil {
		t.Fatal(err)
	}
	if float64(st.Started)/float64(st.Scheduled) < 0.99 {
		t.Fatalf("反例前置失败：全程混合发起率应 ≥0.99（否则未构成稀释），得到 %f", float64(st.Started)/float64(st.Scheduled))
	}
	oc, v := JudgeOutcome(steadyJudgeInput(st, DefaultSLO()))
	if oc != OutcomeInvalidGenerator || !containsViolation(v, "generator_ratio_overall") {
		t.Fatalf("预热不得稀释稳态发起率：应 INVALID_GENERATOR(generator_ratio_overall)，得到 %s %v", oc, v)
	}
}

// 反例：预热 2000 条全确认 + 稳态 2 条 1 确认 1 拒绝——全程确认率 0.9995 通过，稳态 0.5 必须 FAIL。
func TestJudgeWarmupCannotDiluteSteadyConfirmRate(t *testing.T) {
	base := int64(30_000_000)
	steadyStart := base + 20_000
	steadyEnd := steadyStart + 10_000
	var evs []Event
	for k := 1; k <= 2000; k++ {
		healthyMsgEvents(&evs, LogicalID("runT", 0, k), base+int64(k), 2001, 2002, true)
	}
	healthyMsgEvents(&evs, LogicalID("runT", 1, 10001), steadyStart+100, 2002, 2001, true)
	lid2 := LogicalID("runT", 1, 10002)
	evs = append(evs,
		Event{T: EvSched, TS: steadyStart + 200, Logical: lid2},
		Event{T: EvStart, TS: steadyStart + 201, Logical: lid2, Sender: 2002, Recipient: 2001},
		Event{T: EvWire, TS: steadyStart + 202, Logical: lid2},
		Event{T: EvReject, TS: steadyStart + 230, Logical: lid2, Code: -1},
	)
	st, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 1_000_000,
		SteadyStartMs: steadyStart, SteadyEndMs: steadyEnd, DeliveryDeadlineMs: steadyEnd + 60_000})
	if err != nil {
		t.Fatal(err)
	}
	if st.ConfirmRate < 0.999 {
		t.Fatalf("反例前置失败：全程确认率应 ≥0.999，得到 %f", st.ConfirmRate)
	}
	oc, v := JudgeOutcome(steadyJudgeInput(st, DefaultSLO()))
	if oc != OutcomeFail || !containsViolation(v, "confirm_rate") {
		t.Fatalf("预热不得稀释稳态确认率：应 FAIL(confirm_rate)，得到 %s %v", oc, v)
	}
}

// 反例：稳态 cohort 为空而预热健康——消息场景不得 PASS。
func TestJudgeNoSteadyCohortNotPass(t *testing.T) {
	base := int64(40_000_000)
	var evs []Event
	for k := 1; k <= 5; k++ { // 全部在预热窗口内
		healthyMsgEvents(&evs, LogicalID("runT", 0, k), base+int64(k), 2001, 2002, true)
	}
	st, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 1_000_000,
		SteadyStartMs: base + 100_000, SteadyEndMs: base + 110_000, DeliveryDeadlineMs: base + 200_000})
	if err != nil {
		t.Fatal(err)
	}
	oc, v := JudgeOutcome(steadyJudgeInput(st, DefaultSLO()))
	if oc != OutcomeInconclusive || !containsViolation(v, "no_steady_cohort") {
		t.Fatalf("稳态 cohort 空不得 PASS：应 INCONCLUSIVE(no_steady_cohort)，得到 %s %v", oc, v)
	}
}

// 反例：预热 2000 条干净接收 + 稳态 1 条消息 3 次推送（2 重复）——全程重复率 2/2003 通过，
// 稳态重复率 2/3 必须 FAIL(raw_dup_rate)。
func TestJudgeWarmupCannotDiluteSteadyDupRate(t *testing.T) {
	base := int64(50_000_000)
	steadyStart := base + 20_000
	steadyEnd := steadyStart + 10_000
	var evs []Event
	for k := 1; k <= 2000; k++ {
		healthyMsgEvents(&evs, LogicalID("runT", 0, k), base+int64(k), 2001, 2002, true)
	}
	lid := LogicalID("runT", 1, 10001)
	healthyMsgEvents(&evs, lid, steadyStart+100, 2002, 2001, true)
	for i := 1; i <= 2; i++ { // 稳态窗口内的重复推送
		evs = append(evs, Event{T: EvPush, TS: steadyStart + 100 + int64(i)*10,
			Logical: lid, Sender: 2002, Recipient: 2001})
	}
	st, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 1_000_000,
		SteadyStartMs: steadyStart, SteadyEndMs: steadyEnd, DeliveryDeadlineMs: steadyEnd + 60_000})
	if err != nil {
		t.Fatal(err)
	}
	if st.RawDupRate > DefaultSLO().RawDupRateMax {
		t.Fatalf("反例前置失败：全程重复率应 ≤%f，得到 %f", DefaultSLO().RawDupRateMax, st.RawDupRate)
	}
	oc, v := JudgeOutcome(steadyJudgeInput(st, DefaultSLO()))
	if oc != OutcomeFail || !containsViolation(v, "raw_dup_rate") {
		t.Fatalf("预热不得稀释稳态重复率：应 FAIL(raw_dup_rate)，得到 %s %v", oc, v)
	}
}

// ---- R07-7：乱序统计按真实首达顺序（确定性） ----

// reorderEvents 按切片顺序构造首达：第 i 个元素在 base+i*100 首达（到达顺序与 seq 解耦）。
func reorderEvents(seqs []int, base int64) []Event {
	var evs []Event
	for i, seq := range seqs {
		at := base + int64(i)*100
		lid := LogicalID("runT", 0, seq)
		evs = append(evs,
			Event{T: EvSched, TS: at, Logical: lid},
			Event{T: EvStart, TS: at + 1, Logical: lid, Sender: 2001, Recipient: 2002},
			Event{T: EvWire, TS: at + 2, Logical: lid},
			Event{T: EvConfirm, TS: at + 10, Logical: lid},
			Event{T: EvPush, TS: at + 20, Logical: lid, Sender: 2001, Recipient: 2002},
		)
	}
	return evs
}

// 多次运行稳定性：seq 1,3,2 首达顺序 → 恒为 1 次回退、分母 2（修复前 map 遍历序随机）。
func TestReconReorderDeterministicAcrossRuns(t *testing.T) {
	for i := 0; i < 200; i++ {
		evs := reorderEvents([]int{1, 3, 2}, 60_000_000)
		st, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 100000})
		if err != nil {
			t.Fatal(err)
		}
		if st.ReorderEvents != 1 || st.ReorderDenominator != 2 {
			t.Fatalf("第 %d 次运行乱序统计不稳定：events=%d denom=%d（期望恒 1/2）",
				i, st.ReorderEvents, st.ReorderDenominator)
		}
	}
}

// 多流：A→B 有序（0 回退）与 B←C 乱序（1 回退）分列，互不串流。
func TestReconReorderMultiStream(t *testing.T) {
	base := int64(70_000_000)
	var evs []Event
	// 流1：2001→2002，首达序 seq 1,2,3（有序，0 回退）
	for i, seq := range []int{1, 2, 3} {
		at := base + int64(i)*100
		lid := LogicalID("runT", 0, seq)
		evs = append(evs,
			Event{T: EvSched, TS: at, Logical: lid},
			Event{T: EvStart, TS: at + 1, Logical: lid, Sender: 2001, Recipient: 2002},
			Event{T: EvPush, TS: at + 20, Logical: lid, Sender: 2001, Recipient: 2002},
		)
	}
	// 流2：2003→2002，首达序 seq 1,3,2（1 回退）
	for i, seq := range []int{1, 3, 2} {
		at := base + 10_000 + int64(i)*100
		lid := LogicalID("runT", 1, seq)
		evs = append(evs,
			Event{T: EvSched, TS: at, Logical: lid},
			Event{T: EvStart, TS: at + 1, Logical: lid, Sender: 2003, Recipient: 2002},
			Event{T: EvPush, TS: at + 20, Logical: lid, Sender: 2003, Recipient: 2002},
		)
	}
	model := DeliveryModel{Kind: "c2c", SenderUIDs: []uint64{2001, 2003}, C2CPeer: map[int]uint64{0: 2002, 1: 2002}}
	for i := 0; i < 100; i++ {
		st, err := Reconcile(evs, model, ReconOptions{MaxEvents: 100000})
		if err != nil {
			t.Fatal(err)
		}
		if st.ReorderEvents != 1 {
			t.Fatalf("多流乱序：流1 有序+流2 一次回退应恒 1，得到 %d（第 %d 次）", st.ReorderEvents, i)
		}
		if st.ReorderDenominator != 4 {
			t.Fatalf("分母 = (3-1)+(3-1)=4，得到 %d", st.ReorderDenominator)
		}
	}
}

// 同毫秒事件：按持久化事件 Seq 定义确定性顺序；重复推送不产生新流成员。
func TestReconReorderSameMsStableAndDupIgnored(t *testing.T) {
	base := int64(80_000_000)
	mk := func(inputOrder []int) []Event {
		// 同一毫秒 T 内到达 seq2(Seq=10) 与 seq1(Seq=20)：首达顺序 = 持久化 Seq 顺序 → seq2 先到 → 1 次回退
		T := base + 1000
		var evs []Event
		for _, seq := range inputOrder {
			evSeq := int64(0)
			if seq == 2 {
				evSeq = 10
			} else {
				evSeq = 20
			}
			lid := LogicalID("runT", 0, seq)
			evs = append(evs,
				Event{T: EvSched, TS: base, Logical: lid},
				Event{T: EvStart, TS: base + 1, Logical: lid, Sender: 2001, Recipient: 2002},
				Event{Seq: evSeq, T: EvPush, TS: T, Logical: lid, Sender: 2001, Recipient: 2002},
			)
		}
		// 重复推送（更晚的持久化 Seq，同毫秒）：不得改变统计
		evs = append(evs, Event{Seq: 99, T: EvPush, TS: T, Logical: LogicalID("runT", 0, 2), Sender: 2001, Recipient: 2002})
		return evs
	}
	for _, order := range [][]int{{2, 1}, {1, 2}} {
		for i := 0; i < 50; i++ {
			st, err := Reconcile(mk(order), c2CModel(), ReconOptions{MaxEvents: 100000})
			if err != nil {
				t.Fatal(err)
			}
			if st.ReorderEvents != 1 || st.ReorderDenominator != 1 {
				t.Fatalf("同毫秒首达序（持久化 Seq）输入序 %v：应恒 events=1 denom=1，得到 %d/%d",
					order, st.ReorderEvents, st.ReorderDenominator)
			}
		}
	}
}

// ---- R07-4：preflight 预算校验（预计事件含群 fanout 对比回放预算） ----

func TestPreflightBudgetRejections(t *testing.T) {
	acc := writeAccounts(t, 4)
	// m1：10/s×60s=600 条 → 事件 ≈4800 > maxReplayEvents=1000 → 拒绝
	p := goodProfileForPreflight(t, acc)
	p.MaxReplayEvents = 1000
	res := Preflight(p)
	if res.Err == nil || !strings.Contains(res.Err.Error(), "maxReplayEvents") {
		t.Fatalf("预计事件超回放预算应拒绝: %v", res.Err)
	}
	// 计划条数超预算：600 > maxPlanEntries=100 → 拒绝
	p2 := goodProfileForPreflight(t, acc)
	p2.MaxPlanEntries = 100
	res2 := Preflight(p2)
	if res2.Err == nil || !strings.Contains(res2.Err.Error(), "maxPlanEntries") {
		t.Fatalf("预计计划条数超预算应拒绝: %v", res2.Err)
	}
	// g1 fanout：10 成员 ×10/s×60s → 事件 =600×(6+2×10)=15600 > 1000 → 拒绝（fanout 必须计入）
	p3 := goodProfileForPreflight(t, acc)
	p3.ScenarioID = "g1"
	p3.groupMembers = []uint64{3001, 3002, 3003, 3004, 3005, 3006, 3007, 3008, 3009, 3010}
	p3.GroupSenders = 2
	p3.MaxReplayEvents = 1000
	p3.MaxPlanEntries = 100000
	res3 := Preflight(p3)
	if res3.Err == nil || !strings.Contains(res3.Err.Error(), "maxReplayEvents") {
		t.Fatalf("群 fanout 事件规模超回放预算应拒绝: %v", res3.Err)
	}
	// 预算充足：通过（不误伤）
	p4 := goodProfileForPreflight(t, acc)
	if res4 := Preflight(p4); res4.Err != nil {
		t.Fatalf("预算充足不应拒绝: %v", res4.Err)
	}
}

// R07-API-PENDING（占位恢复点）：TestProfileValidationNoPlanBuild 与
// TestReconNullPercentilesWhenNoSamples 依赖本轮新增 API（EstimatePlanEntries /
// *float64 分位数），随源码改动一并恢复——避免以编译失败冒充行为 RED。

// ---- R07-2：总时限与取消贯穿（注入短时限 + 阻塞 fake） ----

// 阻塞登录 + 短总时限：有界并发爬坡下，时限打断后所有在途登录随 ctx 取消返回，
// 快速中止、ABORTED、未启动的账号不再发登录、返回后无泄漏 worker 继续登录。
func TestRunnerDeadlineAbortsBlockingLogin(t *testing.T) {
	fc := newFakeCluster(t, nil)
	const total = 200
	prof := testProfile(t, "c1", total)
	prof.RampUpPerSec = 50 // 全局钳制 50/s：600ms 内只能启动 ~30 个
	prof.Warmup = 0
	prof.Steady = 5 * time.Second // 远超总时限：验证时限优先于阶段配置
	prof.Drain = 100 * time.Millisecond
	prof.AccountsFile = writeAccounts(t, total)
	prof.deadlineOverride = 600 * time.Millisecond
	var calls atomic.Int64
	deps := fakeLoginDeps(fc)
	deps.Login = func(ctx context.Context, username, password string) (*LoginResult, error) {
		calls.Add(1)
		<-ctx.Done() // 阻塞 fake：只有取消/总限期能解除（不靠后台 goroutine 包住不可取消函数）
		return nil, ctx.Err()
	}
	start := time.Now()
	rep, err := RunScenario(context.Background(), prof, "run-deadline-login", deps, nil)
	elapsed := time.Since(start)
	if err != nil {
		t.Fatal(err)
	}
	if elapsed > 5*time.Second {
		t.Fatalf("总时限应快速中止（600ms 限），实际 %v", elapsed)
	}
	if rep.StopReason != StopDeadline || rep.Outcome != OutcomeAborted {
		t.Fatalf("总时限到达应 stop=deadline/ABORTED，得到 %s/%s", rep.StopReason, rep.Outcome)
	}
	got := calls.Load()
	if got >= total {
		t.Fatalf("时限应打断 50/s 有界爬坡（600ms≈30 个），实际已全部启动 %d", got)
	}
	time.Sleep(200 * time.Millisecond)
	if got2 := calls.Load(); got2 != got {
		t.Fatalf("RunScenario 返回后登录不得继续：%d 增长到 %d", got, got2)
	}
}

// 总时限打断爬坡等待：已建连的资源全部退出（清理完成）。
func TestRunnerDeadlineAbortsRampSleep(t *testing.T) {
	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "c1", 4)
	prof.RampUpPerSec = 100                 // 爬坡间隔 10ms
	prof.Warmup = 0
	prof.Steady = 2 * time.Second
	prof.Drain = 100 * time.Millisecond
	prof.CleanupTimeout = 2 * time.Second
	prof.AccountsFile = writeAccounts(t, 4)
	prof.deadlineOverride = 25 * time.Millisecond // 落在第 3 次爬坡等待内
	start := time.Now()
	rep, err := RunScenario(context.Background(), prof, "run-deadline-ramp", fakeLoginDeps(fc), nil)
	elapsed := time.Since(start)
	if err != nil {
		t.Fatal(err)
	}
	if elapsed > 5*time.Second {
		t.Fatalf("总时限应快速中止，实际 %v", elapsed)
	}
	if rep.StopReason != StopDeadline || rep.Outcome != OutcomeAborted {
		t.Fatalf("应 stop=deadline/ABORTED，得到 %s/%s", rep.StopReason, rep.Outcome)
	}
	if rep.Conn.HandshakeOK < 1 {
		t.Fatalf("前置失败：25ms 内应至少建连 1 个，得到 %d", rep.Conn.HandshakeOK)
	}
	if int64(rep.Cleanup.ConnectionsClosed) != rep.Conn.HandshakeOK {
		t.Fatalf("中止后已建连资源必须全部退出：closed=%d handshakeOK=%d",
			rep.Cleanup.ConnectionsClosed, rep.Conn.HandshakeOK)
	}
	if rep.Conn.HandshakeOK >= int64(prof.Connections) {
		t.Fatalf("总时限应在爬坡完成前打断：建连 %d 不应达上限 %d", rep.Conn.HandshakeOK, prof.Connections)
	}
}

// 调用者 ctx 取消同样贯穿（区别于内部总时限）。
func TestRunnerCallerCtxCancelAborts(t *testing.T) {
	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "c1", 4)
	prof.Steady = 3 * time.Second
	prof.AccountsFile = writeAccounts(t, 4)
	ctx, cancel := context.WithCancel(context.Background())
	go func() {
		time.Sleep(300 * time.Millisecond)
		cancel()
	}()
	rep, err := RunScenario(ctx, prof, "run-ctx-cancel", fakeLoginDeps(fc), nil)
	if err != nil {
		t.Fatal(err)
	}
	if rep.StopReason != StopSigterm || rep.Outcome != OutcomeAborted {
		t.Fatalf("调用者取消应 ABORTED，得到 %s/%s", rep.StopReason, rep.Outcome)
	}
}

// ---- R07-5：日志 IO 失败进入结果（不 PASS） ----

// failingCloseShard 写入成功、Close 失败（模拟最终 flush 失败）。
type failingCloseShard struct{}

func (failingCloseShard) Write(p []byte) (int, error) { return len(p), nil }
func (failingCloseShard) Flush() error                { return nil }
func (failingCloseShard) Close() error                { return errors.New("injected: 最终 flush 失败") }

// C1 最终 flush 失败（Dropped=0）：不得 PASS，必须 INCONCLUSIVE + events_io_error + 可追溯原因。
func TestRunnerC1FlushFailNotPass(t *testing.T) {
	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "c1", 4)
	prof.AccountsFile = writeAccounts(t, 4)
	deps := fakeLoginDeps(fc)
	deps.MakeEventLog = func(dir string, opts EventLogOptions) (*EventLog, error) {
		el, err := NewEventLog(dir, opts)
		if err != nil {
			return nil, err
		}
		el.openShard = func(path string) (shardWriter, error) { return failingCloseShard{}, nil }
		return el, nil
	}
	rep, err := RunScenario(context.Background(), prof, "run-flush-fail", deps, nil)
	if err != nil {
		t.Fatal(err)
	}
	if rep.EventsDropped != 0 {
		t.Fatalf("前置：本反例为 flush 失败而非溢出，Dropped 应 0，得到 %d", rep.EventsDropped)
	}
	if rep.Outcome == OutcomePass {
		t.Fatal("最终 flush 失败不得 PASS（证据不完整）")
	}
	if rep.Outcome != OutcomeInconclusive || !containsViolation(rep.Violations, "events_io_error") {
		t.Fatalf("应 INCONCLUSIVE(events_io_error)，得到 %s %v", rep.Outcome, rep.Violations)
	}
	if rep.EvidenceErr == "" {
		t.Fatal("证据失败原因必须可追溯（evidenceError 非空）")
	}
}

// 截断分片（回放发现事件行损坏）：不得 PASS，INCONCLUSIVE + events_replay_corrupt。
func TestRunnerTruncatedShardNotPass(t *testing.T) {
	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "c1", 4)
	prof.AccountsFile = writeAccounts(t, 4)
	deps := fakeLoginDeps(fc)
	deps.ReplayEvents = func(dir string, fn func(Event) error) error {
		// 模拟磁盘分片截断：把首个分片砍半，产生半行损坏
		ents, rerr := os.ReadDir(dir)
		if rerr != nil {
			return rerr
		}
		for _, e := range ents {
			if strings.HasPrefix(e.Name(), "events-") && strings.HasSuffix(e.Name(), ".jsonl") {
				p := filepath.Join(dir, e.Name())
				data, derr := os.ReadFile(p)
				if derr != nil {
					return derr
				}
				if len(data) > 4 {
					if terr := os.WriteFile(p, data[:len(data)-4], 0o644); terr != nil {
						return terr
					}
				}
				break
			}
		}
		return ReplayEvents(dir, fn)
	}
	rep, err := RunScenario(context.Background(), prof, "run-truncated", deps, nil)
	if err != nil {
		t.Fatal(err)
	}
	if rep.Outcome == OutcomePass {
		t.Fatal("分片截断不得 PASS")
	}
	if rep.Outcome != OutcomeInconclusive || !containsViolation(rep.Violations, "events_replay_corrupt") {
		t.Fatalf("应 INCONCLUSIVE(events_replay_corrupt)，得到 %s %v", rep.Outcome, rep.Violations)
	}
	if !strings.Contains(rep.EvidenceErr, "损坏") {
		t.Fatalf("应指明事件行损坏: %q", rep.EvidenceErr)
	}
}

// 回放预算超限：故障小样本（预算 3 条）→ INCONCLUSIVE、原因可追溯、
// 回调调用次数 ≤ 预算+1（append 前检查，不读全文件）。
func TestRunnerReplayBudgetBoundedNotPass(t *testing.T) {
	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "m1", 2)
	prof.MessageRatePerSec = 10
	prof.Steady = 1 * time.Second
	prof.AccountsFile = writeAccounts(t, 2)
	prof.MaxReplayEvents = 3 // 故障注入：远小于实际事件量（~50 条）
	var calls atomic.Int64
	deps := fakeLoginDeps(fc)
	deps.ReplayEvents = func(dir string, fn func(Event) error) error {
		return ReplayEvents(dir, func(ev Event) error {
			calls.Add(1)
			return fn(ev)
		})
	}
	rep, err := RunScenario(context.Background(), prof, "run-budget", deps, nil)
	if err != nil {
		t.Fatal(err)
	}
	if rep.Outcome != OutcomeInconclusive || !containsViolation(rep.Violations, "replay_budget_exceeded") {
		t.Fatalf("回放预算超限应 INCONCLUSIVE(replay_budget_exceeded)，得到 %s %v", rep.Outcome, rep.Violations)
	}
	if !strings.Contains(rep.EvidenceErr, "maxReplayEvents") {
		t.Fatalf("超限原因必须可追溯: %q", rep.EvidenceErr)
	}
	if got := calls.Load(); got > int64(prof.MaxReplayEvents)+1 {
		t.Fatalf("回放必须在 append 前检查预算（回调 ≤ 预算+1=%d），得到 %d 次调用",
			prof.MaxReplayEvents+1, got)
	}
}

// summary 写失败：RunScenario 必须以非 nil 错误返回（CLI 语义），不静默吞掉。
func TestRunnerSummaryWriteFailReturnsError(t *testing.T) {
	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "c1", 4)
	prof.Steady = 200 * time.Millisecond
	prof.AccountsFile = writeAccounts(t, 4)
	deps := fakeLoginDeps(fc)
	deps.WriteSummary = func(runDir string, rep *RunReport) error {
		return errors.New("injected: 磁盘满")
	}
	rep, err := RunScenario(context.Background(), prof, "run-summary-fail", deps, nil)
	if err == nil {
		t.Fatal("summary 写失败必须返回错误，不得静默吞掉")
	}
	if !strings.Contains(err.Error(), "summary.json") {
		t.Fatalf("错误应指明 summary 写入失败: %v", err)
	}
	if rep == nil || rep.Outcome != OutcomePass {
		t.Fatalf("运行本身健康应 PASS（summary 失败与运行判定分开呈现），得到 %v", rep)
	}
}

// ---- R07-4：LoadProfile 校验不构建计划 + 估算纯函数 ----

// 计划条数估算必须是纯算术：LoadProfile 校验阶段不得构建计划（R07-4：
// maxPlanEntries 非法/参数错误聚合时也不得触发分配；错误信息仍须聚合返回）。
func TestProfileValidationNoPlanBuild(t *testing.T) {
	s := validM1Profile + "maxPlanEntries=0\n"
	s = strings.Replace(s, "messageRatePerSec=100", "messageRatePerSec=20000", 1)
	s = strings.Replace(s, "connections=100", "connections=4", 1)
	if _, err := LoadProfile(writeProfile(t, s)); err == nil || !strings.Contains(err.Error(), "maxPlanEntries") {
		t.Fatalf("maxPlanEntries=0 应报错并指明预算键: %v", err)
	}
	// 估算 API：纯函数（不分配计划切片），由校验/预检与预算比较使用
	if n, err := EstimatePlanEntries(0, 60*time.Second, 10); err != nil || n != 600 {
		t.Fatalf("估算 10/s×60s 应 600，得到 %d err=%v", n, err)
	}
	if n, err := EstimatePlanEntries(60*time.Second, 300*time.Second, 100); err != nil || n != 33000 {
		t.Fatalf("估算 100/s×(30+300)s 应 33000，得到 %d err=%v", n, err)
	}
	if _, err := EstimatePlanEntries(0, 6000*time.Second, 2_000_000_000); err == nil {
		t.Fatal("溢出级速率×时长估算应报错")
	}
	if n, err := EstimatePlanEntries(0, time.Second, 0); err != nil || n != 0 {
		t.Fatalf("rate=0 应估算 0，得到 %d err=%v", n, err)
	}
}

// ACK/送达零样本：分位数必须输出 null（不完整的必测项），不得以 0 冒充。
func TestReconNullPercentilesWhenNoSamples(t *testing.T) {
	base := int64(90_000_000)
	lid := LogicalID("runT", 0, 1)
	evs := []Event{
		Event{T: EvSched, TS: base, Logical: lid},
		Event{T: EvStart, TS: base + 1, Logical: lid, Sender: 2001, Recipient: 2002},
		Event{T: EvTimeout, TS: base + 1100, Logical: lid}, // 发起但无确认 → 无 ACK/送达样本
	}
	st, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 100000})
	if err != nil {
		t.Fatal(err)
	}
	if st.AckSamples != 0 || st.DeliverySamples != 0 {
		t.Fatalf("前置：应无样本，得到 ack=%d delivery=%d", st.AckSamples, st.DeliverySamples)
	}
	if st.AckP99Ms != nil || st.DeliveryP99Ms != nil {
		t.Fatal("零样本分位数必须为 nil（JSON null），不得以数值冒充")
	}
	noSamples := []Event{
		Event{T: EvSched, TS: base, Logical: lid},
		Event{T: EvNotStarted, TS: base + 1, Logical: lid, Reason: "inflight_full"},
	}
	st2, err := Reconcile(noSamples, c2CModel(), ReconOptions{MaxEvents: 100000})
	if err != nil {
		t.Fatal(err)
	}
	if st2.AckP99Ms != nil || st2.DeliveryP99Ms != nil || st2.SchedDelayP99Ms != nil {
		t.Fatalf("零样本分位数必须为 nil，得到 ack=%v delivery=%v sched=%v",
			st2.AckP99Ms, st2.DeliveryP99Ms, st2.SchedDelayP99Ms)
	}
	b, _ := json.Marshal(st2)
	if !strings.Contains(string(b), "\"AckP99Ms\":null") || !strings.Contains(string(b), "\"DeliveryP99Ms\":null") {
		t.Fatalf("JSON 应输出 null（样本缺失项不完整呈现），得到 %s", b)
	}
	// 有样本时非 nil 且取值正确
	if st2.SchedDelayP99Ms != nil { // 上一组（timeout）有 sched 样本已在 st 校验
		t.Fatal("notstarted 无调度样本应为 nil")
	}
	st3, err := Reconcile(healthyC2CEvents(), c2CModel(), ReconOptions{MaxEvents: 100000})
	if err != nil {
		t.Fatal(err)
	}
	if st3.AckP99Ms == nil || st3.DeliveryP99Ms == nil || st3.SchedDelayP99Ms == nil {
		t.Fatal("有样本时不得为 nil")
	}
}
