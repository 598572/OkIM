package internal

import (
	"strings"
	"testing"
	"time"
)

// 07 §3.1/§6：内容 256 字节含 runId/logicalId/senderSeq ASCII 标识；按时间计划的到达速率，
// 预热期平滑增加到目标值；发送者轮询分配。纯函数，手工可枚举样本逐项断言。

func TestBuildContentExactSizeAndMarkers(t *testing.T) {
	c, err := BuildContent("run-20260907-x", 3, 17, 256)
	if err != nil {
		t.Fatal(err)
	}
	if len(c) != 256 {
		t.Fatalf("内容应精确 256 字节，得到 %d", len(c))
	}
	for i := 0; i < len(c); i++ {
		if c[i] > 127 {
			t.Fatalf("内容应为 ASCII（UTF-8 兼容），第 %d 字节越界", i)
		}
	}
	if !strings.Contains(c, "run=run-20260907-x") {
		t.Fatalf("内容应含 run 标识: %q", c[:60])
	}
	if !strings.Contains(c, "snd=3") || !strings.Contains(c, "seq=17") {
		t.Fatalf("内容应含发送者序号与序列: %q", c[:60])
	}
}

func TestBuildContentPrefixOverflow(t *testing.T) {
	longRun := strings.Repeat("r", 300)
	if _, err := BuildContent(longRun, 0, 1, 256); err == nil {
		t.Fatal("runId 超长导致前缀超过目标尺寸应报错，而不是截断标识")
	}
}

func TestParseContentMarkerRoundTrip(t *testing.T) {
	c, err := BuildContent("runX", 5, 42, 128)
	if err != nil {
		t.Fatal(err)
	}
	runID, snd, seq, ok := ParseContentMarker(c)
	if !ok {
		t.Fatal("合法内容应解析成功")
	}
	if runID != "runX" || snd != 5 || seq != 42 {
		t.Fatalf("往返解析不符: run=%s snd=%d seq=%d", runID, snd, seq)
	}
	if _, _, _, ok := ParseContentMarker("garbage no markers"); ok {
		t.Fatal("无标识内容应解析失败")
	}
}

func TestLogicalID(t *testing.T) {
	if got := LogicalID("runX", 5, 42); got != "runX:5:42" {
		t.Fatalf("logicalId 格式不符: %s", got)
	}
}

// 相邻配对：数值排序后 (0,1)(2,3)…；乱序输入也按数值排序；奇数个数报错
func TestPairAdjacentSortsAndPairs(t *testing.T) {
	pairs, err := PairAdjacent([]int64{30, 10, 20, 40})
	if err != nil {
		t.Fatal(err)
	}
	want := [][2]int64{{10, 20}, {30, 40}}
	if len(pairs) != 2 || pairs[0] != want[0] || pairs[1] != want[1] {
		t.Fatalf("数值排序相邻配对不符: %v", pairs)
	}
	if _, err := PairAdjacent([]int64{1, 2, 3}); err == nil {
		t.Fatal("奇数个账号应报错（M1 要求两两配对）")
	}
}

// 速率计划手工样本：warmup=2s 线性爬坡到 R=10/s，steady=1s。
// 爬坡期累计 N(t)=R·t²/(2W)，取 q=k-1 的时间槽左端点；
// 稳态 k=11 → q=10 → t=2s；总数 = 10·(2/2+1)=20，不把最后一条放到3s停发点。
func TestBuildRatePlanHandComputed(t *testing.T) {
	plan := BuildRatePlan(2*time.Second, 1*time.Second, 10, 3)
	if len(plan) != 20 {
		t.Fatalf("总消息数应 20，得到 %d", len(plan))
	}
	// 第 1 条：q=0，t=0。
	if d := plan[0].OffsetMs; d != 0 {
		t.Fatalf("第 1 条到点应为0ms，得到 %d", d)
	}
	// 第 10 条：q=9，t=√(3.6)s，向下量化为1897ms。
	if d := plan[9].OffsetMs; d != 1897 {
		t.Fatalf("第 10 条到点应为1897ms，得到 %d", d)
	}
	// 第 11 条：q=10，t=2s（稳态首槽）。
	if d := plan[10].OffsetMs; d != 2000 {
		t.Fatalf("第 11 条到点应为2000ms，得到 %d", d)
	}
	// 单调不减
	for i := 1; i < len(plan); i++ {
		if plan[i].OffsetMs < plan[i-1].OffsetMs {
			t.Fatalf("到点时刻应单调不减：第 %d 条 %d < 前 %d", i, plan[i].OffsetMs, plan[i-1].OffsetMs)
		}
	}
	// 发送者轮询：k mod 3
	for k, p := range plan {
		if want := k % 3; p.SenderIdx != want {
			t.Fatalf("第 %d 条应派给发送者 %d，得到 %d", k, want, p.SenderIdx)
		}
	}
	// 每发送者各自序列从 1 递增：发送者 0 得 k=0,3,6,… → seq=1,2,3…
	seqs := map[int]int{}
	for _, p := range plan {
		seqs[p.SenderIdx]++
		if p.Seq != seqs[p.SenderIdx] {
			t.Fatalf("发送者 %d 序列应递增，期望 %d 得到 %d", p.SenderIdx, seqs[p.SenderIdx], p.Seq)
		}
	}
}

func TestBuildRatePlanDegenerate(t *testing.T) {
	if got := BuildRatePlan(60*time.Second, 300*time.Second, 0, 10); len(got) != 0 {
		t.Fatalf("rate=0（C1 无业务消息）应得空计划，得到 %d 条", len(got))
	}
	if got := BuildRatePlan(0, time.Second, 100, 1); len(got) != 100 {
		t.Fatalf("warmup=0 纯稳态 100/s×1s 应 100 条，得到 %d", len(got))
	}
	// warmup=0 第 1 条位于首槽左端0ms，末条990ms。
	if d := BuildRatePlan(0, time.Second, 100, 1)[0].OffsetMs; d != 0 {
		t.Fatalf("warmup=0 首条应 0ms，得到 %d", d)
	}
}

// R03-5：重复 UID 必须拒绝——自配对/同账号双连接会制造错误在线量与假接收。
func TestPairAdjacentRejectsDuplicateUID(t *testing.T) {
	if _, err := PairAdjacent([]int64{10, 20, 10, 30}); err == nil {
		t.Fatal("重复 UID 应报错，不得静默配对")
	}
	if _, err := PairAdjacent([]int64{10, 20, 30, 40}); err != nil {
		t.Fatalf("正常输入不应报错: %v", err)
	}
}

// R03-5：计划分配前预算校验——1000 msg/s × 1000s = 100 万条，预算 1000 时必须
// 在分配前拒绝（返回错误且不占用内存），不能等写盘阶段才发现计划占满内存。
func TestBuildRatePlanBoundedRejectsOverBudget(t *testing.T) {
	plan, err := BuildRatePlanBounded(10*time.Second, 1000*time.Second, 1000, 1, 1000)
	if err == nil {
		t.Fatalf("超预算计划必须返回错误，得到了 %d 条（已分配）", len(plan))
	}
	if plan != nil {
		t.Fatal("超预算时不得返回已分配的计划切片")
	}
	// 预算内正常返回
	plan2, err := BuildRatePlanBounded(0, 1*time.Second, 10, 1, 1000)
	if err != nil || len(plan2) != 10 {
		t.Fatalf("预算内应正常出计划: %d %v", len(plan2), err)
	}
}

// R03-5：profile 快速拒绝非法/极大计划（分配前）
func TestProfileRejectsPlanOverBudget(t *testing.T) {
	s := validM1Profile + "maxPlanEntries=100\n" // 100 msg/s × (60/2+300)s = 33000 条 > 100
	if _, err := LoadProfile(writeProfile(t, s)); err == nil {
		t.Fatal("计划条数超预算应在 LoadProfile 快速拒绝")
	} else if !strings.Contains(err.Error(), "maxPlanEntries") && !strings.Contains(err.Error(), "计划") {
		t.Fatalf("错误信息应指明计划预算: %v", err)
	}
}

// 完整的 N 个发送时间槽必须位于阶段内部，不能把第 N 条排在停发时刻。
func TestBuildRatePlanExcludesPhaseEndWithoutDroppingMessages(t *testing.T) {
	for _, tc := range []struct {
		warmup, steady time.Duration
		rate           int
	}{
		{0, time.Second, 10},
		{2 * time.Second, time.Second, 10},
		{600 * time.Millisecond, 400 * time.Millisecond, 3},
		{0, time.Millisecond, 3000},
		{0, 1500 * time.Microsecond, 2000},
	} {
		plan := BuildRatePlan(tc.warmup, tc.steady, tc.rate, 2)
		n, err := EstimatePlanEntries(tc.warmup, tc.steady, tc.rate)
		if err != nil || int64(len(plan)) != n {
			t.Fatalf("计划条数变少：%+v len=%d want=%d err=%v", tc, len(plan), n, err)
		}
		for _, p := range plan {
			if p.OffsetMs < 0 || time.Duration(p.OffsetMs)*time.Millisecond >= tc.warmup+tc.steady {
				t.Fatalf("计划落在阶段外：%+v offset=%d", tc, p.OffsetMs)
			}
		}
	}
	plan := BuildRatePlan(0, time.Second, 10, 2)
	for i, p := range plan {
		if p.OffsetMs != int64(i)*100 {
			t.Fatalf("10 个均匀时间槽应为 0..900ms，第%d条=%d", i+1, p.OffsetMs)
		}
	}
	// A=R*W/2 非整数时，仍按真实累计量分段，不按 floor(A) 切断预热。
	fractional := BuildRatePlan(600*time.Millisecond, 400*time.Millisecond, 3, 2)
	if len(fractional) != 2 || fractional[0].OffsetMs != 0 || fractional[1].OffsetMs != 633 {
		t.Fatalf("分数累计量落点应0/633ms：%+v", fractional)
	}
	fractional = BuildRatePlan(250*time.Millisecond, time.Second, 10, 2)
	if fractional[1].OffsetMs != 223 {
		t.Fatalf("q=1<A=1.25 仍在预热：%+v", fractional[1])
	}
}
