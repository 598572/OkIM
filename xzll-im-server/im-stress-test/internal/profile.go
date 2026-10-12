package internal

import (
	"crypto/sha256"
	"net"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"math"
	"os"
	"sort"
	"strconv"
	"strings"
	"time"
)

// Profile 单轮运行配置（08 §6 + R06 硬化）：properties 键值对；凭据只引用仓库外文件路径。
type Profile struct {
	SpecVersion, ScenarioID, ClientModel  string
	Target, AuthBase, AccountsFile        string
	GroupMembersFile                      string
	SourceIPs                             []string // ch08 十万连接：多源 IP（逗号分隔），拨号轮询绑定，突破单元组 64K 端口上限
	Connections, RampUpPerSec             int
	MessageSizeBytes, MessageRatePerSec   int
	RandomSeed                            int64
	Warmup, Steady, Drain, CleanupTimeout time.Duration
	AckTimeout, Heartbeat                 time.Duration
	C2CPerConnInflight                    int
	GroupSenders                          int
	GroupID                               int64
	ReadRatio                             int // T1：已读回执比例 %（0=关闭）
	ReadThrottleCount                     int // T1：满 N 条冲刷一次水位线
	ReadThrottleMs                        int // T1：距上次回执超 N ms 也冲刷
	StormRatio                            int // T2：重连风暴断开比例 %（0=关闭）
	StormStartSec                         int // T2：稳态开始后多少秒触发
	StormSpreadMs                         int // T2：断开动作的错峰总时长
	StormReconnectJitterMs                int // T2：每槽重连随机延迟上限
	StormRecoverySec                      int // T2：全部重连完成的预算（超时判 FAIL）
	ResultsDir                            string
	MetricsAddr                           string // B 批：profile 路径 /metrics 监听地址（默认 :19000）
	MaxRunSec                             int    // B 批：本轮实际总时限（秒，含登录/建连/收尾；≤600 硬上限）
	MaxReplayEvents                       int
	MaxPlanEntries                        int
	CalibrationRun                        bool // R06-3：校准运行显式标记（缩短 phase/非 256B 只在此时允许）
	SLO                                   SloThresholds

	deadlineOverride time.Duration // R07-2：总时限测试注入（无配置键；生产恒用 maxTotalRunSeconds）

	groupMembers []uint64    // g1：冻结群成员（排序后，已查重；单群=全体，多群=全体拼接）
	groupSpecs   []GroupSpec // g1 T3：多群规格（单群时长度 1）
}

// GroupSpec 一个群的规格（T3 多群：成员文件可为 [{groupId,members[]},...] 数组）。
type GroupSpec struct {
	GroupID int64
	Members []uint64 // 排序后已查重
}

// GroupSpecs 多群规格（单群时长度 1；非 g1 为空）。
// 兼容：直接构造 Profile 只填 groupMembers/GroupID 的调用方（单测）在此派生单群。
func (p *Profile) GroupSpecs() []GroupSpec {
	if len(p.groupSpecs) == 0 && len(p.groupMembers) > 0 {
		return []GroupSpec{{GroupID: p.GroupID, Members: p.groupMembers}}
	}
	return p.groupSpecs
}

// GroupMembers 冻结群成员清单（g1；其他场景为空）。
func (p *Profile) GroupMembers() []uint64 { return p.groupMembers }

// 硬上界（R06-5）：用户配置极大上限不能消除有界要求。
const (
	hardMaxReplayEvents = 200_000_000 // ch08 v2：S2 群扇出(~45M) 与 S7 耐力 10K×30min(~146M 估) 需放宽（130 /home 195G 余量已核）
	hardMaxPlanEntries  = 50_000_000
	maxTotalRunSeconds  = 600 // 本轮小流量阶段总时长上界（07 §3.2：小流量 ≤10 分钟）
	maxRampUpPerSec     = 5000 // 连接建连速度上限（v69：50/s 使十万连接爬坡 33 分钟，实测 nginx/connect 可承载数千/s，放宽至 5000 与运行时上限一致）
)

// 正式模板（07 §3.1 场景定义 + §3.2 阶段；R2-1：非校准运行必须匹配，
// 偏离必须显式 calibrationRun=true——不能仅相信调用者给的 false）。
const (
	formalWarmup        = 60 * time.Second
	formalSteady        = 300 * time.Second
	formalDrain         = 60 * time.Second
	formalCleanup       = 60 * time.Second
	formalM1Connections = 1000 // 1000 用户 = 500 对
	formalG1MinMembers  = 200  // 200/500/1000 成员全员在线
	formalG1SendersMin  = 10   // 每群发送者下限（ch08 S2：按目标速率上调，dispatch≈发送者×1/受理时延）
	enduranceSteady     = 1800 * time.Second // ch08 v2 S7：耐力档稳态 30min
	// C1 正式形态：100 连接档（已验证）与 10000 连接档（C1-10000，作者批准）两者皆可
	formalC1MaxRunSeconds = 5400 // C1 十万连接档总时限上限（100K@100conn/s 爬坡 1000s+暖机+稳态+收尾）

)

// knownKeys 白名单（R06-1：未知键报错，E1b 未实现配置不得静默丢弃）
var knownKeys = map[string]bool{
	"specVersion": true, "scenarioId": true, "clientModel": true,
	"target": true, "authBase": true, "accountsFile": true, "groupMembersFile": true, "sourceIps": true,
	"connections": true, "rampUpPerSec": true,
	"messageSizeBytes": true, "messageRatePerSec": true, "randomSeed": true,
	"warmupSec": true, "steadySec": true, "drainSec": true, "cleanupTimeoutSec": true,
	"ackTimeoutMs": true, "heartbeatMs": true,
	"c2cPerConnInflight": true, "groupSenders": true, "groupId": true,
	"readRatio": true, "readThrottleCount": true, "readThrottleMs": true,
	"stormRatio": true, "stormStartSec": true, "stormSpreadMs": true,
	"stormReconnectJitterMs": true, "stormRecoverySec": true,
	"resultsDir": true, "maxReplayEvents": true, "maxPlanEntries": true,
	"metricsAddr": true, "maxRunSec": true,
	"calibrationRun":         true,
	"slo.ackLatencyP99MaxMs": true, "slo.deliveryP95MaxMs": true, "slo.deliveryP99MaxMs": true,
}

// ProfileHash 文件内容 SHA-256（报告回指配置用）。
func ProfileHash(path string) (string, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return "", err
	}
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:]), nil
}

// LoadProfile 解析并校验。校验失败返回聚合错误（一次性列全，便于 preflight 输出）。
func LoadProfile(path string) (*Profile, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("profile 不可读: %w", err)
	}
	kv := map[string]string{}
	for _, line := range strings.Split(string(data), "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		idx := strings.Index(line, "=")
		if idx <= 0 {
			return nil, fmt.Errorf("profile 行格式错误（应为 key=value）: %q", line)
		}
		k := strings.TrimSpace(line[:idx])
		if !knownKeys[k] {
			return nil, fmt.Errorf("未知配置键 %q（E1 未支持；E1b 行为不得靠未知键静默生效）", k)
		}
		if _, dup := kv[k]; dup {
			return nil, fmt.Errorf("配置键重复: %q", k)
		}
		kv[k] = strings.TrimSpace(line[idx+1:])
	}

	p := &Profile{
		SpecVersion:      kv["specVersion"],
		ScenarioID:       kv["scenarioId"],
		ClientModel:      kv["clientModel"],
		Target:           kv["target"],
		AuthBase:         kv["authBase"],
		AccountsFile:     kv["accountsFile"],
		GroupMembersFile: kv["groupMembersFile"],
		SourceIPs:        parseSourceIPs(kv["sourceIps"]),
		ResultsDir:       kv["resultsDir"],
		SLO:              DefaultSLO(),
	}
	var errs []string
	getInt := func(key string, def int) int {
		v, ok := kv[key]
		if !ok || v == "" {
			return def
		}
		n, err := strconv.Atoi(v)
		if err != nil {
			errs = append(errs, fmt.Sprintf("%s 非数字: %q", key, v))
			return def
		}
		return n
	}
	getSec := func(key string, def time.Duration) time.Duration {
		v, ok := kv[key]
		if !ok || v == "" {
			return def
		}
		f, err := strconv.ParseFloat(v, 64)
		if err != nil || math.IsNaN(f) || math.IsInf(f, 0) {
			errs = append(errs, fmt.Sprintf("%s 非有限数字: %q", key, v))
			return def
		}
		return time.Duration(f * float64(time.Second))
	}

	// R06-1：版本与模型精确匹配
	if p.SpecVersion != "1" {
		errs = append(errs, fmt.Sprintf("specVersion 必须为 1（当前仅支持版本 1），得到 %q", p.SpecVersion))
	}
	if p.ClientModel == "" {
		p.ClientModel = "delivery-only" // 缺省=当前唯一实现（显式写入报告）
	} else if p.ClientModel != "delivery-only" {
		errs = append(errs, fmt.Sprintf("clientModel 仅支持 delivery-only（E1 基础模型），得到 %q", p.ClientModel))
	}
	switch p.ScenarioID {
	case "c1", "m1", "g1":
	default:
		errs = append(errs, fmt.Sprintf("scenarioId 非法: %q（允许 c1/m1/g1）", p.ScenarioID))
	}
	if p.Target == "" {
		errs = append(errs, "target 缺失")
	}
	if p.AuthBase == "" {
		p.AuthBase = "http://192.168.1.101:8090"
	}
	if p.AccountsFile == "" {
		errs = append(errs, "accountsFile 缺失（凭据只允许引用仓库外文件）")
	}
	if p.ResultsDir == "" {
		p.ResultsDir = "runs"
	}
	p.CalibrationRun = kv["calibrationRun"] == "true"

	p.Connections = getInt("connections", 0)
	p.RampUpPerSec = getInt("rampUpPerSec", 3)
	p.MessageSizeBytes = getInt("messageSizeBytes", 256)
	p.MessageRatePerSec = getInt("messageRatePerSec", 0)
	p.RandomSeed = int64(getInt("randomSeed", 20260907))
	p.Warmup = getSec("warmupSec", 60*time.Second)
	p.Steady = getSec("steadySec", 300*time.Second)
	p.Drain = getSec("drainSec", 60*time.Second)
	p.CleanupTimeout = getSec("cleanupTimeoutSec", 60*time.Second)
	p.AckTimeout = 10 * time.Second
	if v, ok := kv["ackTimeoutMs"]; ok && v != "" {
		if ms, err := strconv.ParseInt(v, 10, 64); err == nil {
			p.AckTimeout = time.Duration(ms) * time.Millisecond
		} else {
			errs = append(errs, fmt.Sprintf("ackTimeoutMs 非数字: %q", v))
		}
	}
	p.Heartbeat = 25 * time.Second
	if v, ok := kv["heartbeatMs"]; ok && v != "" {
		if ms, err := strconv.ParseInt(v, 10, 64); err == nil {
			p.Heartbeat = time.Duration(ms) * time.Millisecond
		} else {
			errs = append(errs, fmt.Sprintf("heartbeatMs 非数字: %q", v))
		}
	}
	p.C2CPerConnInflight = getInt("c2cPerConnInflight", 32)
	p.GroupSenders = getInt("groupSenders", 10)
	p.GroupID = int64(getInt("groupId", 0))
	// T1 已读回执：readRatio=0 关闭（默认）；>0 时节流批/时长缺省 20 条/1s
	p.ReadRatio = getInt("readRatio", 0)
	if p.ReadRatio > 0 {
		p.ReadThrottleCount = getInt("readThrottleCount", 20)
		p.ReadThrottleMs = getInt("readThrottleMs", 1000)
		if p.ReadRatio > 100 {
			errs = append(errs, fmt.Sprintf("readRatio=%d 须在 [0,100]", p.ReadRatio))
		}
		if p.ReadThrottleCount < 1 || p.ReadThrottleMs < 1 {
			errs = append(errs, fmt.Sprintf("readThrottleCount/readThrottleMs 须 ≥1（got %d/%d）", p.ReadThrottleCount, p.ReadThrottleMs))
		}
	}
	// T2 重连风暴：stormRatio=0 关闭（默认）；>0 时其余缺省 30/5000/2000/90
	p.StormRatio = getInt("stormRatio", 0)
	if p.StormRatio > 0 {
		if p.StormRatio > 100 {
			errs = append(errs, fmt.Sprintf("stormRatio=%d 须在 [0,100]", p.StormRatio))
		}
		p.StormStartSec = getInt("stormStartSec", 30)
		p.StormSpreadMs = getInt("stormSpreadMs", 5000)
		p.StormReconnectJitterMs = getInt("stormReconnectJitterMs", 2000)
		p.StormRecoverySec = getInt("stormRecoverySec", 90)
		if p.StormStartSec < 1 || p.StormSpreadMs < 1 || p.StormReconnectJitterMs < 1 || p.StormRecoverySec < 1 {
			errs = append(errs, "storm* 时间参数须 ≥1")
		}
		if p.Steady > 0 && p.StormStartSec >= int(p.Steady.Seconds()) {
			errs = append(errs, fmt.Sprintf("stormStartSec=%d 须小于稳态时长 %ds（风暴必须在稳态窗内触发）", p.StormStartSec, int(p.Steady.Seconds())))
		}
	}
	p.MaxReplayEvents = getInt("maxReplayEvents", 5_000_000)
	p.MaxPlanEntries = getInt("maxPlanEntries", 5_000_000)
	p.MetricsAddr = kv["metricsAddr"]
	if p.MetricsAddr == "" {
		p.MetricsAddr = ":19000" // 兼容默认
	}
	p.MaxRunSec = getInt("maxRunSec", 600) // 兼容默认=硬上限

	// R06-1/R06-2：SLO 覆盖只允许有限值且等值/收紧（生效值全部入报告）
	tightenFloat := func(key string, frozen float64, out *float64) {
		v, ok := kv[key]
		if !ok || v == "" {
			return
		}
		f, err := strconv.ParseFloat(v, 64)
		if err != nil || math.IsNaN(f) || math.IsInf(f, 0) {
			errs = append(errs, fmt.Sprintf("%s 非有限浮点: %q", key, v))
			return
		}
		if f > frozen {
			errs = append(errs, fmt.Sprintf("%s=%v 放宽了冻结阈值 %v（只允许等值/收紧）", key, f, frozen))
			return
		}
		*out = f
	}
	tightenFloat("slo.ackLatencyP99MaxMs", DefaultSLO().AckLatencyP99MaxMs, &p.SLO.AckLatencyP99MaxMs)
	tightenFloat("slo.deliveryP95MaxMs", DefaultSLO().DeliveryP95MaxMs, &p.SLO.DeliveryP95MaxMs)
	tightenFloat("slo.deliveryP99MaxMs", DefaultSLO().DeliveryP99MaxMs, &p.SLO.DeliveryP99MaxMs)

	// ---- 结构与范围校验（R06-3/R06-4） ----
	if p.Connections < 1 {
		errs = append(errs, "connections 必须 ≥1")
	}
	if err := ValidatePolicy([]string{p.Target}, p.Connections, p.AuthBase); err != nil {
		errs = append(errs, err.Error()) // 含 >100 上限拒绝（无 bypass 参数）
	}
	if p.Heartbeat <= 0 || p.Heartbeat >= 30*time.Second {
		errs = append(errs, fmt.Sprintf("heartbeatMs=%d 须在 (0,30000)（0/负数使 ticker panic；≥30000 触发服务端读空闲断开）", p.Heartbeat.Milliseconds()))
	}
	if p.AckTimeout <= 0 {
		errs = append(errs, "ackTimeoutMs 必须 >0")
	}
	if p.RampUpPerSec < 1 || p.RampUpPerSec > maxRampUpPerSec {
		errs = append(errs, fmt.Sprintf("rampUpPerSec=%d 须在 [1,%d]（建连速度上限 07 §3.2）", p.RampUpPerSec, maxRampUpPerSec))
	}
	if p.Warmup < 0 {
		errs = append(errs, "warmupSec 不可为负")
	}
	if p.Steady <= 0 {
		errs = append(errs, "steadySec 必须 >0（0 稳态无样本）")
	}
	if p.Drain <= 0 {
		errs = append(errs, "drainSec 必须 >0")
	}
	if p.CleanupTimeout <= 0 {
		errs = append(errs, "cleanupTimeoutSec 必须 >0")
	}
	if p.C2CPerConnInflight < 1 || p.C2CPerConnInflight > 32 {
		errs = append(errs, fmt.Sprintf("c2cPerConnInflight=%d 须在 [1,32]（07 §6）", p.C2CPerConnInflight))
	}
	if p.MaxReplayEvents < 1 || p.MaxReplayEvents > hardMaxReplayEvents {
		errs = append(errs, fmt.Sprintf("maxReplayEvents=%d 须在 [1,%d]（硬上界，配置更大值不能消除有界要求）", p.MaxReplayEvents, hardMaxReplayEvents))
	}
	if p.MaxPlanEntries < 1 || p.MaxPlanEntries > hardMaxPlanEntries {
		errs = append(errs, fmt.Sprintf("maxPlanEntries=%d 须在 [1,%d]", p.MaxPlanEntries, hardMaxPlanEntries))
	}
	// 消息尺寸：正式运行固定 256B（07 §3.1）；校准运行允许其他固定尺寸（1024 对照等）
	if !p.CalibrationRun && p.MessageSizeBytes != 256 {
		errs = append(errs, fmt.Sprintf("messageSizeBytes=%d：正式运行必须 256（校准/尺寸对照需 calibrationRun=true）", p.MessageSizeBytes))
	}
	if p.CalibrationRun && (p.MessageSizeBytes < 1 || p.MessageSizeBytes > 4096) {
		errs = append(errs, "messageSizeBytes 须在 [1,4096]")
	}
	// 速率：m1/g1 必须为正；c1 无业务消息必须为 0；负数一律拒绝
	switch p.ScenarioID {
	case "c1":
		if p.MessageRatePerSec != 0 {
			errs = append(errs, fmt.Sprintf("c1 无业务消息，messageRatePerSec 必须 0，得到 %d", p.MessageRatePerSec))
		}
	case "m1", "g1":
		if p.MessageRatePerSec <= 0 {
			errs = append(errs, fmt.Sprintf("%s 需要 messageRatePerSec>0，得到 %d", p.ScenarioID, p.MessageRatePerSec))
		}
	}
	// m1 两两配对：偶数且 ≥2
	if p.ScenarioID == "m1" && p.Connections >= 1 {
		if p.Connections < 2 || p.Connections%2 != 0 {
			errs = append(errs, fmt.Sprintf("m1 connections=%d 须为 ≥2 的偶数（数值排序相邻两两配对）", p.Connections))
		}
	}
	// g1：成员清单加载与校验（T3：单群对象或多群数组）
	if p.ScenarioID == "g1" {
		if p.GroupMembersFile == "" {
			errs = append(errs, "g1 需要 groupMembersFile（真实群与成员清单引用）")
		}
		if p.GroupSenders < 1 || p.GroupSenders > p.Connections {
			errs = append(errs, fmt.Sprintf("groupSenders=%d 须在 [1,%d]（禁止静默缩小请求值）", p.GroupSenders, p.Connections))
		}
		if p.GroupMembersFile != "" {
			specs, mErr := loadGroupMembersFile(p.GroupMembersFile, p.GroupID)
			if mErr != nil {
				errs = append(errs, mErr.Error())
			} else {
				p.groupSpecs = specs
				total := 0
				for _, g := range specs {
					total += len(g.Members)
				}
				p.groupMembers = make([]uint64, 0, total)
				for _, g := range specs {
					p.groupMembers = append(p.groupMembers, g.Members...)
				}
				if len(specs) > 1 && p.GroupID != 0 {
					errs = append(errs, fmt.Sprintf("多群成员文件（%d 群）不应再设置 groupId=%d", len(specs), p.GroupID))
				}
				if len(specs) == 1 && specs[0].GroupID != 0 && p.GroupID != 0 && specs[0].GroupID != p.GroupID {
					errs = append(errs, fmt.Sprintf("groupMembersFile groupId=%d 与 profile groupId=%d 不一致", specs[0].GroupID, p.GroupID))
				}
				if p.Connections != total {
					errs = append(errs, fmt.Sprintf("g1 要求全员在线：connections=%d ≠ 成员总数 %d", p.Connections, total))
				}
				minSize := len(p.groupMembers)
				for _, g := range specs {
					if len(g.Members) < minSize {
						minSize = len(g.Members)
					}
				}
				if p.GroupSenders > minSize {
					errs = append(errs, fmt.Sprintf("groupSenders=%d 超过最小群规模 %d", p.GroupSenders, minSize))
				}
			}
		}
	}
	// R2-1：校准标识不可冒充正式场景。非校准运行必须匹配正式模板；
	// 当前 100 连接保护内正式 M1/G1（1000 连接 / ≥200 成员）无法运行——
	// 保护拒绝仍然生效，小规模/缩短运行只能以 calibrationRun=true 显式校准。
	if !p.CalibrationRun {
		var mism []string
		// v66：C1 五万/十万连接档（9/9 批准计划）阶段模板 = 预热60s/稳态1800s/收尾120s/清理120s
		c1LargeTier := p.ScenarioID == "c1" && (p.Connections == 50000 || p.Connections == 100000)
		if c1LargeTier {
			if p.Warmup != 60*time.Second || p.Steady != 1800*time.Second ||
				p.Drain != 120*time.Second || p.CleanupTimeout != 120*time.Second {
				mism = append(mism, "C1 大连接档阶段须 预热60s/稳态1800s/收尾120s/清理120s")
			}
		} else if p.Warmup == formalWarmup && p.Steady == enduranceSteady &&
			p.Drain == formalDrain && p.CleanupTimeout == formalCleanup {
			// ch08 v2 S7：耐力档正式模板（稳态 1800s，30min）——门禁不变，仅时长档位
		} else if p.Warmup != formalWarmup || p.Steady != formalSteady ||
			p.Drain != formalDrain || p.CleanupTimeout != formalCleanup {
			mism = append(mism, "阶段须 预热60s/稳态300s/收尾60s/清理60s（或耐力档 60/1800/60/60）")
		}
		switch p.ScenarioID {
		case "m1":
			if p.Connections != formalM1Connections {
				mism = append(mism, "M1 连接数须 1000（1000 用户=500 对）")
			}
		case "g1":
			if len(p.groupMembers) < formalG1MinMembers {
				mism = append(mism, "G1 成员数须 ≥200（全员在线）")
			}
			if p.GroupSenders < formalG1SendersMin {
				mism = append(mism, fmt.Sprintf("G1 发送者数须 ≥%d", formalG1SendersMin))
			}
		case "c1":
			if p.Connections != 100 && p.Connections != 10000 && p.Connections != 50000 && p.Connections != 100000 {
				mism = append(mism, "C1 连接数须 100（已验证档）/ 10000（万连接档）/ 50000 / 100000（9/9 批准的十万连接计划档）")
			}
		}
		if len(mism) > 0 {
			errs = append(errs, fmt.Sprintf("calibrationRun=false 与正式模板不符（%s）：小规模/缩短运行必须 calibrationRun=true，不得冒充正式场景", strings.Join(mism, "、")))
		}
	}
	// R03-5/R06-5/R07-4：计划条数预算校验——纯算术估算，不构建计划切片。
	// 任何累计参数错误（connections 极大、maxPlanEntries 非法等）在校验阶段
	// 都不得触发分配（旧实现调用 BuildRatePlanBounded 会按 senderCount/总数预分配）。
	if p.ScenarioID != "c1" && p.MessageRatePerSec > 0 && p.MaxPlanEntries >= 1 {
		if total, estErr := EstimatePlanEntries(p.Warmup, p.Steady, p.MessageRatePerSec); estErr != nil {
			errs = append(errs, estErr.Error())
		} else if total > int64(p.MaxPlanEntries) {
			errs = append(errs, fmt.Sprintf("计划条数 %d 超过 maxPlanEntries 预算 %d（分配前拒绝；压低速率/时长或经批准提高预算）", total, p.MaxPlanEntries))
		}
	}
	// B 批/maxRunSec：实际总时限（含登录/建连/收尾）——C1 万连接档上限 900；
	// 五万/十万连接档（9/9 批准计划，formalC1MaxRunSeconds 原已声明未接线）上限 5400；其余 600
	runLimit := maxTotalRunSeconds
	isEndurance := p.Steady == enduranceSteady && p.Warmup == formalWarmup &&
		p.Drain == formalDrain && p.CleanupTimeout == formalCleanup
	if isEndurance {
		runLimit = 3600 // ch08 v2 S7：耐力档总时限（30min 稳态 + 收尾余量）
	} else if p.ScenarioID == "c1" {
		if p.Connections >= 50000 {
			runLimit = formalC1MaxRunSeconds
		} else {
			runLimit = maxTotalRunSeconds + 300
		}
	}
	if p.MaxRunSec < 1 || p.MaxRunSec > runLimit {
		errs = append(errs, fmt.Sprintf("maxRunSec=%d 须在 [1,%d]（实际总时限硬上限；仅 c1 允许 %d）", p.MaxRunSec, runLimit, runLimit))
	}
	// R06-3：总时长硬上界（ceil 建连爬坡，不向下取整）；预计阶段长度超过 maxRunSec 即拒绝
	if total := p.EstimatedDuration(); total > time.Duration(runLimit)*time.Second {
		errs = append(errs, fmt.Sprintf("预计总时长 %v 超过本轮上限 %v（缩短 phase 须 calibrationRun=true 且仍受此限）", total, time.Duration(runLimit)*time.Second))
	} else if total > time.Duration(p.MaxRunSec)*time.Second {
		errs = append(errs, fmt.Sprintf("预计总时长 %v 超过 maxRunSec=%d（收紧 phase 或调大 maxRunSec≤%d，不放宽 SLO）", total, p.MaxRunSec, runLimit))
	}
	if len(errs) > 0 {
		return nil, fmt.Errorf("profile 校验失败: %s", strings.Join(errs, "; "))
	}
	return p, nil
}

// loadGroupMembersFile 加载冻结群成员清单：JSON 单群 {groupId, members:[]number}
// 或多群数组 [{groupId, members[]}, ...]（T3）。每群排序、查重。
// expectGroupID 非 0 时仅单群校验一致性（多群不做群 ID 白名单，由 groupSenders 上限约束）。
func loadGroupMembersFile(path string, expectGroupID int64) ([]GroupSpec, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("groupMembersFile 不可读: %w", err)
	}
	dedupSort := func(members []uint64) ([]uint64, error) {
		out := append([]uint64(nil), members...)
		sort.Slice(out, func(i, j int) bool { return out[i] < out[j] })
		for i := 1; i < len(out); i++ {
			if out[i] == out[i-1] {
				return nil, fmt.Errorf("群成员 UID 重复: %d", out[i])
			}
		}
		return out, nil
	}
	// 先按数组解析；失败回退单群对象（向后兼容）
	var arr []struct {
		GroupID int64    `json:"groupId"`
		Members []uint64 `json:"members"`
	}
	if err := json.Unmarshal(data, &arr); err == nil && len(arr) > 0 {
		specs := make([]GroupSpec, 0, len(arr))
		for _, g := range arr {
			if len(g.Members) == 0 {
				return nil, fmt.Errorf("groupMembersFile 存在空成员群 groupId=%d", g.GroupID)
			}
			members, err := dedupSort(g.Members)
			if err != nil {
				return nil, err
			}
			specs = append(specs, GroupSpec{GroupID: g.GroupID, Members: members})
		}
		return specs, nil
	}
	var mf struct {
		GroupID int64    `json:"groupId"`
		Members []uint64 `json:"members"`
	}
	if err := json.Unmarshal(data, &mf); err != nil {
		return nil, fmt.Errorf("groupMembersFile JSON 解析失败: %w", err)
	}
	if len(mf.Members) == 0 {
		return nil, fmt.Errorf("groupMembersFile 成员为空")
	}
	if mf.GroupID != 0 && expectGroupID != 0 && mf.GroupID != expectGroupID {
		return nil, fmt.Errorf("groupMembersFile groupId=%d 与 profile groupId=%d 不一致", mf.GroupID, expectGroupID)
	}
	members, err := dedupSort(mf.Members)
	if err != nil {
		return nil, err
	}
	return []GroupSpec{{GroupID: mf.GroupID, Members: members}}, nil
}

// EstimatedPlanMessages 预计逻辑消息数（R06-5/R07-4：纯算术，不分配计划切片）。
func (p *Profile) EstimatedPlanMessages() int {
	if p.ScenarioID == "c1" {
		return 0
	}
	n, err := EstimatePlanEntries(p.Warmup, p.Steady, p.MessageRatePerSec)
	if err != nil || n < 0 { // 溢出级输入：交由预算校验拒绝，这里不产生大数
		return math.MaxInt32
	}
	return int(n)
}

// EstimatedEvents 预计事件规模（发送侧 ~6 事件/条 + 接收侧 fanout；磁盘预算估算）。
// T3 多群：fanout 取平均群规模（Σ成员/群数）。
func (p *Profile) EstimatedEvents() int {
	msgs := p.EstimatedPlanMessages()
	fanout := 1
	if p.ScenarioID == "g1" && len(p.groupMembers) > 0 {
		groups := len(p.groupSpecs)
		if groups < 1 {
			groups = 1
		}
		fanout = len(p.groupMembers) / groups
	}
	return msgs * (6 + 2*fanout)
}

// EstimatedDuration 预计总时长（R06-3：建连爬坡按 ceil，不向下取整）。
func (p *Profile) EstimatedDuration() time.Duration {
	ramp := p.RampUpPerSec
	if ramp < 1 {
		ramp = 1 // 校验层另行拒绝；这里只保证不除零
	}
	rampSec := (p.Connections + ramp - 1) / ramp
	return time.Duration(rampSec)*time.Second + p.Warmup + p.Steady + p.Drain + p.CleanupTimeout
}

// parseSourceIPs 解析逗号分隔的源 IP 列表（ch08 十万连接多源拨号）；空白项忽略。
func parseSourceIPs(csv string) []string {
	if csv == "" {
		return nil
	}
	var out []string
	for _, part := range strings.Split(csv, ",") {
		part = strings.TrimSpace(part)
		if part == "" {
			continue
		}
		if net.ParseIP(part) == nil {
			return nil // 非法 IP 整体视为未配置，由 validate 报错
		}
		out = append(out, part)
	}
	return out
}
