package internal

import (
	"fmt"
	"testing"
)

func sparkReorderPerm3(evs [3]Event) [][]Event {
	return [][]Event{
		{evs[0], evs[1], evs[2]},
		{evs[0], evs[2], evs[1]},
		{evs[1], evs[0], evs[2]},
		{evs[1], evs[2], evs[0]},
		{evs[2], evs[0], evs[1]},
		{evs[2], evs[1], evs[0]},
	}
}

func TestReconSteadyDupOrderIndependentWithWarmupMultiRecipientEcho(t *testing.T) {
	base := int64(50_000_000)
	steadyStart := base + 1_000
	steadyEnd := steadyStart + 10_000
	deadline := steadyEnd + 2_000
	warmupLid := LogicalID("runS", 0, 1)
	targetLid := LogicalID("runS", 0, 2)

	model := DeliveryModel{
		Kind:         "group",
		SenderUIDs:   []uint64{3001},
		GroupMembers: []uint64{3001, 3002, 3003},
	}

	// 预热消息在稳态窗口外，不计入 cohort（防止预热噪声污染）。
	warmup := []Event{
		{T: EvSched, TS: steadyStart - 1_000, Logical: warmupLid},
		{T: EvStart, TS: steadyStart - 999, Logical: warmupLid, Sender: 3001, Recipient: 3002},
		{T: EvWire, TS: steadyStart - 998, Logical: warmupLid},
		{T: EvConfirm, TS: steadyStart - 950, Logical: warmupLid},
		{T: EvPush, TS: steadyStart - 900, Logical: warmupLid, Sender: 3001, Recipient: 3002, Seq: 900},
	}

	// 稳态目标消息：3 个预期人（含回显）+ 同键两次截止前push+一次截止后push（3!全排列）。
	targetBase := []Event{
		{T: EvSched, TS: steadyStart, Logical: targetLid},
		{T: EvStart, TS: steadyStart + 1, Logical: targetLid, Sender: 3001},
		{T: EvWire, TS: steadyStart + 2, Logical: targetLid},
		{T: EvConfirm, TS: steadyStart + 20, Logical: targetLid},
		{T: EvPush, TS: steadyStart + 120, Logical: targetLid, Sender: 3001, Recipient: 3001, Seq: 10}, // 回显
		{T: EvPush, TS: steadyStart + 250, Logical: targetLid, Sender: 3001, Recipient: 3003, Seq: 11}, // 另一位接收人
	}
	var beforeA = Event{
		T: EvPush, TS: steadyStart + 310, Logical: targetLid, Sender: 3001, Recipient: 3002, Seq: 40,
	}
	var beforeB = Event{
		T: EvPush, TS: steadyStart + 310, Logical: targetLid, Sender: 3001, Recipient: 3002, Seq: 30,
	}
	var afterDeadline = Event{
		T: EvPush, TS: deadline + 1, Logical: targetLid, Sender: 3001, Recipient: 3002, Seq: 50,
	}

	expected := struct {
		steadyValid   int64
		steadyDup     int64
		postDeadline  int64
		uniqueRecv    int64
		echoCount     int64
		dupFormula    int64
		expectedTotal int64
	}{
		steadyValid:   4,
		steadyDup:     1,
		postDeadline:  1,
		uniqueRecv:    3,
		echoCount:     1,
		dupFormula:    3,
		expectedTotal: 3,
	}

	for _, arrivalCase := range []struct {
		name string
		aTS  int64
	}{
		{name: "different_ts", aTS: steadyStart + 410},
		{name: "same_ts_different_seq", aTS: steadyStart + 310},
	} {
		a := beforeA
		a.TS = arrivalCase.aTS
		perms := sparkReorderPerm3([3]Event{a, beforeB, afterDeadline})
		for i, perm := range perms {
			t.Run(fmt.Sprintf("%s/perm_%d", arrivalCase.name, i), func(t *testing.T) {
				evs := append([]Event{}, warmup...)
				evs = append(evs, targetBase...)
				evs = append(evs, perm...)

				stats, err := Reconcile(evs, model, ReconOptions{
					MaxEvents:          1_000_000,
					SteadyStartMs:      steadyStart,
					SteadyEndMs:        steadyEnd,
					DeliveryDeadlineMs: deadline,
				})
				if err != nil {
					t.Fatal(err)
				}

				if stats.SteadyValidRecvEvents != expected.steadyValid {
					t.Fatalf("SteadyValidRecvEvents 不一致: got=%d want=%d", stats.SteadyValidRecvEvents, expected.steadyValid)
				}
				if stats.SteadyDuplicateEvents != expected.steadyDup {
					t.Fatalf("SteadyDuplicateEvents 不一致: got=%d want=%d", stats.SteadyDuplicateEvents, expected.steadyDup)
				}
				if stats.PostDeadlineRecvEvents != expected.postDeadline {
					t.Fatalf("PostDeadlineRecvEvents 不一致: got=%d want=%d", stats.PostDeadlineRecvEvents, expected.postDeadline)
				}
				if stats.UniqueReceived != expected.uniqueRecv {
					t.Fatalf("UniqueReceived 不一致: got=%d want=%d", stats.UniqueReceived, expected.uniqueRecv)
				}
				if stats.EchoCount != expected.echoCount {
					t.Fatalf("EchoCount 不一致: got=%d want=%d", stats.EchoCount, expected.echoCount)
				}
				if stats.ExpectedTotal != expected.expectedTotal {
					t.Fatalf("ExpectedTotal 不一致: got=%d want=%d", stats.ExpectedTotal, expected.expectedTotal)
				}
				if stats.MissingCount != 0 {
					t.Fatalf("应无缺失: got=%d", stats.MissingCount)
				}
				if stats.SteadyDuplicateEvents != stats.SteadyValidRecvEvents-expected.dupFormula {
					t.Fatalf("steady dup 公式不成立: dup=%d valid=%d", stats.SteadyDuplicateEvents, stats.SteadyValidRecvEvents)
				}
				if stats.DuplicateEvents != 2 {
					t.Fatalf("全轮重复应为有效事件 6 − 唯一键 4 = 2，得到 %d", stats.DuplicateEvents)
				}
				// 三个 cohort 接收人的首达延迟为 119/249/309ms；选中较晚的
				// 410ms 推送或截止后重推，会使 P99 偏大。相同 TS 时由 Seq=30 定首达。
				if stats.DeliverySamples != 3 || stats.DeliveryP99Ms == nil || *stats.DeliveryP99Ms != 309 {
					t.Fatalf("真实最早首达应产生 3 个延迟样本且 P99=309ms，得到 samples=%d p99=%v",
						stats.DeliverySamples, stats.DeliveryP99Ms)
				}
				input := JudgeInput{
					Scenario:   "g1",
					StopReason: StopCompleted,
					Stats:      stats,
					Conn: ConnectionStats{
						LoginAttempts:     1,
						LoginOK:           1,
						HandshakeAttempts: 1,
						HandshakeOK:       1,
						TargetOnline:      1,
						SteadyMinOnline:   1,
					},
					SLO:       defaultSLO(),
					CleanupOK: true,
					Model:     model,
				}
				outcome, violations := JudgeOutcome(input)
				if outcome != OutcomeFail || !containsViolation(violations, "raw_dup_rate") {
					t.Fatalf("默认 SLO 必须因重复率 1/4 超标而 FAIL 并列出 raw_dup_rate: outcome=%s violations=%v",
						outcome, violations)
				}
				input.SLO.RawDupRateMax = 1.0
				input.SLO.DeliveryP95MaxMs = 1000
				input.SLO.DeliveryP99MaxMs = 1000
				outcome, violations = JudgeOutcome(input)
				if outcome != OutcomePass {
					t.Fatalf("注入宽松 SLO 后同一组事件应稳定 PASS: outcome=%s violations=%v", outcome, violations)
				}
			})
		}
	}
}
