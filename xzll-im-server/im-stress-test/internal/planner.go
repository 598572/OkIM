package internal

import (
	"fmt"
	"math"
	"sort"
	"strconv"
	"strings"
	"time"
)

// 计划器（07 §3.1/§6）：内容标识、相邻配对、到达速率计划。全部纯函数。

// BuildContent 构造固定尺寸消息内容：`run=<runId>|snd=<idx>|seq=<seq>|` + 填充。
// 纯 ASCII（UTF-8 兼容）；前缀超过目标尺寸时报错（截断标识会让对账无法关联，宁可失败）。
func BuildContent(runID string, senderIdx, senderSeq, size int) (string, error) {
	prefix := fmt.Sprintf("run=%s|snd=%d|seq=%d|", runID, senderIdx, senderSeq)
	if len(prefix) > size {
		return "", fmt.Errorf("内容标识前缀 %d 字节超过目标尺寸 %d（runId 过长）", len(prefix), size)
	}
	if size-len(prefix) > 0 {
		return prefix + strings.Repeat("x", size-len(prefix)), nil
	}
	return prefix, nil
}

// ParseContentMarker 解析内容里的标识（接收侧关联依据，runId/snd/seq 均须存在）。
func ParseContentMarker(content string) (runID string, senderIdx, senderSeq int, ok bool) {
	fields := strings.SplitN(content, "|", 4)
	if len(fields) < 3 {
		return "", 0, 0, false
	}
	var run string
	var snd, seq int
	var gotRun, gotSnd, gotSeq bool
	for _, f := range fields[:3] {
		switch {
		case strings.HasPrefix(f, "run="):
			run, gotRun = strings.TrimPrefix(f, "run="), true
		case strings.HasPrefix(f, "snd="):
			v, err := strconv.Atoi(strings.TrimPrefix(f, "snd="))
			if err != nil {
				return "", 0, 0, false
			}
			snd, gotSnd = v, true
		case strings.HasPrefix(f, "seq="):
			v, err := strconv.Atoi(strings.TrimPrefix(f, "seq="))
			if err != nil {
				return "", 0, 0, false
			}
			seq, gotSeq = v, true
		}
	}
	if !gotRun || !gotSnd || !gotSeq {
		return "", 0, 0, false
	}
	return run, snd, seq, true
}

// LogicalID 逻辑消息标识：runId:senderIdx:senderSeq（对账主键，全端一致）。
func LogicalID(runID string, senderIdx, senderSeq int) string {
	return fmt.Sprintf("%s:%d:%d", runID, senderIdx, senderSeq)
}

// PairAdjacent 按 userId 数值排序后相邻配对（07 §3.1：排序→相邻单聊对）。
// 奇数个账号或重复 UID 报错（重复 UID 会制造自配对/同账号双连接的假在线量，R03-5）。
func PairAdjacent(uids []int64) ([][2]int64, error) {
	if len(uids)%2 != 0 {
		return nil, fmt.Errorf("账号数 %d 为奇数，无法两两配对", len(uids))
	}
	if len(uids) == 0 {
		return nil, fmt.Errorf("账号数为 0")
	}
	sorted := append([]int64(nil), uids...)
	sort.Slice(sorted, func(i, j int) bool { return sorted[i] < sorted[j] })
	for i := 1; i < len(sorted); i++ {
		if sorted[i] == sorted[i-1] {
			return nil, fmt.Errorf("UID 重复：%d 出现多次（同账号多连接会破坏配对与在线量语义）", sorted[i])
		}
	}
	pairs := make([][2]int64, 0, len(sorted)/2)
	for i := 0; i < len(sorted); i += 2 {
		pairs = append(pairs, [2]int64{sorted[i], sorted[i+1]})
	}
	return pairs, nil
}

// PlannedSend 一条计划消息：到点偏移、发送者下标、该发送者序列（1 起）。
type PlannedSend struct {
	OffsetMs  int64
	SenderIdx int
	Seq       int
}

// BuildRatePlan 生成到达速率计划：预热 warmup 线性爬坡 0→ratePerSec，随后 steady 匀速。
// 发送机会轮询分配（第 k 条 → 发送者 k mod senderCount）。
// 使用累计到达量时间槽的左端点 q=k-1：爬坡 t=√(2Wq/R)，稳态 t=W+(q−R·W/2)/R。
// 保留估算的全部条数，落点属于 [0,warmup+steady)，不把末条排在停发时刻。
// 内部经 BuildRatePlanBounded（math.MaxInt 预算）；生产路径（runner/profile）必须用带预算版本。
func BuildRatePlan(warmup, steady time.Duration, ratePerSec, senderCount int) []PlannedSend {
	plan, _ := BuildRatePlanBounded(warmup, steady, ratePerSec, senderCount, math.MaxInt)
	return plan
}

// EstimatePlanEntries 计划条数纯算术估算（无任何分配，R07-4）：
// 校验/预检阶段必须用本函数比较预算，不得为估算构建计划切片。
func EstimatePlanEntries(warmup, steady time.Duration, ratePerSec int) (int64, error) {
	if ratePerSec <= 0 || steady <= 0 {
		return 0, nil
	}
	W := warmup.Seconds()
	if W < 0 {
		W = 0
	}
	totalF := float64(ratePerSec) * (W/2 + steady.Seconds())
	if totalF > 1e13 {
		return 0, fmt.Errorf("速率×时长 %g 超出可规划范围（溢出级输入）", totalF)
	}
	return int64(math.Floor(totalF)), nil
}

// BuildRatePlanBounded 分配前先按公式验算总条数，超预算立即返回错误且不分配内存（R03-5）。
// 条数验算走 EstimatePlanEntries 纯算术（R07-4）。
func BuildRatePlanBounded(warmup, steady time.Duration, ratePerSec, senderCount, maxEntries int) ([]PlannedSend, error) {
	if ratePerSec <= 0 || steady <= 0 || senderCount <= 0 {
		return nil, nil
	}
	W := warmup.Seconds()
	if W < 0 {
		W = 0
	}
	total64, err := EstimatePlanEntries(warmup, steady, ratePerSec)
	if err != nil {
		return nil, err
	}
	if int64(maxEntries) > 0 && total64 > int64(maxEntries) {
		return nil, fmt.Errorf("计划条数 %d 超过 maxPlanEntries 预算 %d（分配前拒绝；压低速率/时长或经批准提高预算）", total64, maxEntries)
	}
	total := int(total64)
	rampMass := float64(ratePerSec) * W / 2
	plan := make([]PlannedSend, 0, total)
	senderSeq := make([]int, senderCount)
	for k := 1; k <= total; k++ {
		q := float64(k - 1)
		var t float64
		if W > 0 && q < rampMass {
			t = math.Sqrt(2 * W * q / float64(ratePerSec))
		} else {
			t = W + (q-rampMass)/float64(ratePerSec)
		}
		sender := (k - 1) % senderCount
		senderSeq[sender]++
		plan = append(plan, PlannedSend{
			OffsetMs:  int64(math.Floor(t * 1000)), // 毫秒量化也不得向上越过右边界
			SenderIdx: sender,
			Seq:       senderSeq[sender],
		})
	}
	return plan, nil
}
