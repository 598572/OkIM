package internal

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// 08 §6：profile 必含 specVersion/scenarioId/clientModel/入口/账号引用/连接/爬坡/
// 消息大小/速率/种子/在途上限/phase 时长/SLO/证据目录；preflight 只校验不触碰真实环境。

const validM1Profile = `
# m1 校准 profile（100 连接小规模，非正式模板——正式 M1 需 1000 连接，受 100 上限保护拒绝）
specVersion=1
scenarioId=m1
clientModel=delivery-only
target=192.168.1.101:8090
authBase=http://192.168.1.101:8090
accountsFile=/tmp/does-not-exist-but-preflight-only.csv
connections=100
rampUpPerSec=10
messageSizeBytes=256
messageRatePerSec=100
randomSeed=20260907
warmupSec=60
steadySec=300
drainSec=60
cleanupTimeoutSec=60
ackTimeoutMs=10000
heartbeatMs=25000
c2cPerConnInflight=32
resultsDir=runs
maxReplayEvents=5000000
calibrationRun=true
`

func writeProfile(t *testing.T, content string) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "profile.properties")
	if err := os.WriteFile(p, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestProfileParseValidM1(t *testing.T) {
	p, err := LoadProfile(writeProfile(t, validM1Profile))
	if err != nil {
		t.Fatal(err)
	}
	if p.SpecVersion != "1" || p.ScenarioID != "m1" || p.ClientModel != "delivery-only" {
		t.Fatalf("基础字段不符: %+v", p)
	}
	if p.Connections != 100 || p.RampUpPerSec != 10 {
		t.Fatalf("连接/爬坡不符: %d %d", p.Connections, p.RampUpPerSec)
	}
	if p.MessageRatePerSec != 100 || p.MessageSizeBytes != 256 || p.RandomSeed != 20260907 {
		t.Fatalf("消息参数不符: %+v", p)
	}
	if p.Warmup != 60*time.Second || p.Steady != 300*time.Second || p.Drain != 60*time.Second {
		t.Fatalf("phase 时长不符: %+v", p)
	}
	if p.C2CPerConnInflight != 32 || p.MaxReplayEvents != 5000000 {
		t.Fatalf("在途/预算不符: %+v", p)
	}
}

func TestProfileValidationRules(t *testing.T) {
	cases := []struct {
		name    string
		mutate  func(s string) string
		wantErr string
	}{
		// ch08 批次二后：超大连接数由"预计总时长>上限"先拦截（m1@10002/爬坡10 → 24m41s > 600s）
	{"connections>10000", func(s string) string { return strings.Replace(s, "connections=100", "connections=10002", 1) }, "预计总时长"},
		{"缺 scenarioId", func(s string) string { return strings.Replace(s, "scenarioId=m1\n", "", 1) }, "scenarioId"},
		{"缺 accountsFile", func(s string) string { return strings.Replace(s, "accountsFile=/tmp/does-not-exist-but-preflight-only.csv\n", "", 1) }, "accountsFile"},
		{"非法 scenarioId", func(s string) string { return strings.Replace(s, "scenarioId=m1", "scenarioId=r9", 1) }, "scenarioId"},
		{"connections=0", func(s string) string { return strings.Replace(s, "connections=100", "connections=0", 1) }, "connections"},
		{"非数字速率", func(s string) string { return strings.Replace(s, "messageRatePerSec=100", "messageRatePerSec=abc", 1) }, "messageRatePerSec"},
		{"g1 缺群成员清单", func(s string) string {
			s = strings.Replace(s, "scenarioId=m1", "scenarioId=g1", 1)
			s = strings.Replace(s, "connections=100", "connections=10", 1)
			return s
		}, "groupMembersFile"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			_, err := LoadProfile(writeProfile(t, tc.mutate(validM1Profile)))
			if err == nil || !strings.Contains(err.Error(), tc.wantErr) {
				t.Fatalf("应报含 %q 的错误，得到 %v", tc.wantErr, err)
			}
		})
	}
}

// g1 合法：群成员清单引用 + 群发送者数（成员文件用临时 fixture）
func TestProfileParseValidG1(t *testing.T) {
	mf := filepath.Join(t.TempDir(), "members.json")
	if err := os.WriteFile(mf, []byte(`{"groupId":9000000001,"members":[3010,3001,3005,3003]}`), 0o644); err != nil {
		t.Fatal(err)
	}
	s := strings.Replace(validM1Profile, "scenarioId=m1", "scenarioId=g1", 1)
	s = strings.Replace(s, "connections=100", "connections=4", 1)
	s += "groupMembersFile=" + mf + "\ngroupSenders=2\ngroupId=9000000001\n"
	p, err := LoadProfile(writeProfile(t, s))
	if err != nil {
		t.Fatal(err)
	}
	if p.GroupSenders != 2 || p.GroupID != 9000000001 {
		t.Fatalf("群参数不符: %+v", p)
	}
}

func TestProfileHashStableAndSensitive(t *testing.T) {
	p1 := writeProfile(t, validM1Profile)
	p2 := writeProfile(t, validM1Profile)
	p3 := writeProfile(t, strings.Replace(validM1Profile, "messageRatePerSec=100", "messageRatePerSec=200", 1))
	h1, err := ProfileHash(p1)
	if err != nil {
		t.Fatal(err)
	}
	h2, _ := ProfileHash(p2)
	h3, _ := ProfileHash(p3)
	if h1 != h2 {
		t.Fatal("相同内容哈希应稳定")
	}
	if h1 == h3 {
		t.Fatal("不同内容哈希应不同")
	}
	if len(h1) != 64 {
		t.Fatalf("SHA-256 hex 应 64 字符，得到 %d", len(h1))
	}
}

// SLO 覆盖：未配置用 v1 默认（07 §7），配置后覆盖
func TestProfileSLODefaultsAndOverride(t *testing.T) {
	p, err := LoadProfile(writeProfile(t, validM1Profile))
	if err != nil {
		t.Fatal(err)
	}
	if p.SLO.AckLatencyP99MaxMs != 200 || p.SLO.OnTimeRateMin != 0.999 {
		t.Fatalf("默认 SLO 不符: %+v", p.SLO)
	}
	s := validM1Profile + "slo.ackLatencyP99MaxMs=150\n"
	p2, err := LoadProfile(writeProfile(t, s))
	if err != nil {
		t.Fatal(err)
	}
	if p2.SLO.AckLatencyP99MaxMs != 150 {
		t.Fatalf("SLO 覆盖未生效: %+v", p2.SLO)
	}
}

// R03-5：profile 计划预算键存在时的正常路径（预算充足不拒绝）
func TestProfilePlanBudgetSufficient(t *testing.T) {
	s := validM1Profile + "maxPlanEntries=100000\n"
	if _, err := LoadProfile(writeProfile(t, s)); err != nil {
		t.Fatalf("预算充足不应拒绝: %v", err)
	}
}

// ===== R06：profile 硬化 =====

func TestProfileR06VersionAndModel(t *testing.T) {
	// R06-1：specVersion 只接受 1；clientModel 只接受 delivery-only
	if _, err := LoadProfile(writeProfile(t, strings.Replace(validM1Profile, "specVersion=1", "specVersion=2", 1))); err == nil {
		t.Fatal("specVersion=2 应拒绝（未支持版本）")
	}
	if _, err := LoadProfile(writeProfile(t, strings.Replace(validM1Profile, "clientModel=delivery-only", "clientModel=read-plus", 1))); err == nil {
		t.Fatal("未实现的 clientModel 应拒绝，不得静默按 delivery-only 跑")
	}
	// R06-1：未知键拒绝（read 比例等 E1b 配置不得静默丢弃）
	if _, err := LoadProfile(writeProfile(t, validM1Profile+"readRatio=0.5\n")); err == nil {
		t.Fatal("未知键应报错（E1b 未实现配置不得静默忽略）")
	}
	// R06-1：重复键拒绝
	if _, err := LoadProfile(writeProfile(t, validM1Profile+"connections=100\n")); err == nil {
		t.Fatal("重复键应报错")
	}
	// R06-1：SLO 非法浮点 / NaN / Inf 报错而非静默回退
	for _, bad := range []string{"slo.ackLatencyP99MaxMs=abc", "slo.ackLatencyP99MaxMs=NaN", "slo.ackLatencyP99MaxMs=Inf"} {
		if _, err := LoadProfile(writeProfile(t, validM1Profile+bad+"\n")); err == nil {
			t.Fatalf("非法 SLO 值 %q 应报错", bad)
		}
	}
}

func TestProfileR06SLOOnlyTighten(t *testing.T) {
	// R06-2：只允许等值/收紧
	cases := []struct {
		kv           string
		wantRejected bool
	}{
		{"slo.ackLatencyP99MaxMs=999999", true},  // 放宽 → 拒绝
		{"slo.ackLatencyP99MaxMs=200", false},    // 等值 → 允许
		{"slo.ackLatencyP99MaxMs=150", false},    // 收紧 → 允许
		{"slo.deliveryP95MaxMs=400", true},       // 放宽 → 拒绝
		{"slo.deliveryP99MaxMs=600", true},       // 放宽 → 拒绝
		{"slo.deliveryP95MaxMs=180", false},      // 收紧 → 允许
	}
	for _, tc := range cases {
		_, err := LoadProfile(writeProfile(t, validM1Profile+tc.kv+"\n"))
		if tc.wantRejected && err == nil {
			t.Fatalf("%s 放宽 SLO 应拒绝", tc.kv)
		}
		if !tc.wantRejected && err != nil {
			t.Fatalf("%s 等值/收紧应允许，得到 %v", tc.kv, err)
		}
	}
}

func TestProfileR06Ranges(t *testing.T) {
	cases := []struct {
		name   string
		mutate func(string) string
	}{
		{"heartbeat=0", func(s string) string { return strings.Replace(s, "heartbeatMs=25000", "heartbeatMs=0", 1) }},
		{"负速率", func(s string) string { return strings.Replace(s, "messageRatePerSec=100", "messageRatePerSec=-5", 1) }},
		{"steady=0", func(s string) string { return strings.Replace(s, "steadySec=300", "steadySec=0", 1) }},
		{"warmup负", func(s string) string { return strings.Replace(s, "warmupSec=60", "warmupSec=-1", 1) }},
		{"drain=0", func(s string) string { return strings.Replace(s, "drainSec=60", "drainSec=0", 1) }},
		{"cleanup=0", func(s string) string { return strings.Replace(s, "cleanupTimeoutSec=60", "cleanupTimeoutSec=0", 1) }},
		{"ackTimeout=0", func(s string) string { return strings.Replace(s, "ackTimeoutMs=10000", "ackTimeoutMs=0", 1) }},
		{"rampUp=0", func(s string) string { return strings.Replace(s, "rampUpPerSec=10", "rampUpPerSec=0", 1) }},
		{"rampUp>5000", func(s string) string { return strings.Replace(s, "rampUpPerSec=10", "rampUpPerSec=5001", 1) }},
		{"总时长>600s", func(s string) string { return strings.Replace(s, "steadySec=300", "steadySec=3000", 1) }},
		{"inflight>32", func(s string) string { return strings.Replace(s, "c2cPerConnInflight=32", "c2cPerConnInflight=64", 1) }},
		{"inflight=0", func(s string) string { return strings.Replace(s, "c2cPerConnInflight=32", "c2cPerConnInflight=0", 1) }},
		{"maxReplayEvents超硬上界", func(s string) string { return s + "maxReplayEvents=99999999999\n" }},
		{"m1奇数连接", func(s string) string { return strings.Replace(s, "connections=100", "connections=99", 1) }},
		{"m1连接<2", func(s string) string { return strings.Replace(s, "connections=100", "connections=1", 1) }},
		{"非256B消息", func(s string) string {
			s = strings.Replace(s, "messageSizeBytes=256", "messageSizeBytes=512", 1)
			return strings.Replace(s, "calibrationRun=true", "calibrationRun=false", 1)
		}},
		{"c1带速率", func(s string) string {
			s = strings.Replace(s, "scenarioId=m1", "scenarioId=c1", 1)
			return s
		}},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if _, err := LoadProfile(writeProfile(t, tc.mutate(validM1Profile))); err == nil {
				t.Fatalf("%s 应被拒绝", tc.name)
			}
		})
	}
}

func TestProfileR06G1Constraints(t *testing.T) {
	// g1：groupSenders 必须 1..connections；不得静默 min 缩小
	base := strings.Replace(validM1Profile, "scenarioId=m1", "scenarioId=g1", 1)
	base = strings.Replace(base, "connections=100", "connections=10", 1)
	base += "groupMembersFile=/tmp/no-such-members.json\ngroupSenders=10\ngroupId=9000000001\n"
	if _, err := LoadProfile(writeProfile(t, strings.Replace(base, "groupSenders=10", "groupSenders=20", 1))); err == nil {
		t.Fatal("groupSenders>connections 应拒绝（禁止静默缩小）")
	}
	if _, err := LoadProfile(writeProfile(t, strings.Replace(base, "groupSenders=10", "groupSenders=0", 1))); err == nil {
		t.Fatal("groupSenders=0 应拒绝")
	}
}

// R06-4/R06-5：成员清单存在时校验——重复 UID、成员数≠连接数（G1 全员在线）、发送者⊆成员
func TestProfileR06G1MembersFile(t *testing.T) {
	dir := t.TempDir()
	good := dir + "/members.json"
	if err := os.WriteFile(good, []byte(`{"groupId":9000000001,"members":[3004,3001,3003,3002]}`), 0o644); err != nil {
		t.Fatal(err)
	}
	base := strings.Replace(validM1Profile, "scenarioId=m1", "scenarioId=g1", 1)
	base = strings.Replace(base, "connections=100", "connections=4", 1)
	base += "groupMembersFile=" + good + "\ngroupSenders=2\ngroupId=9000000001\n"
	p, err := LoadProfile(writeProfile(t, base))
	if err != nil {
		t.Fatalf("合法 g1 不应拒绝: %v", err)
	}
	if len(p.GroupMembers()) != 4 || p.GroupMembers()[0] != 3001 {
		t.Fatalf("成员应排序去重加载: %v", p.GroupMembers())
	}

	// 重复 UID
	dup := dir + "/dup.json"
	os.WriteFile(dup, []byte(`{"groupId":1,"members":[1,2,2]}`), 0o644)
	bad := strings.Replace(base, good, dup, 1)
	if _, err := LoadProfile(writeProfile(t, bad)); err == nil {
		t.Fatal("成员重复 UID 应拒绝")
	}

	// 成员数≠连接数
	bad2 := strings.Replace(base, "connections=4", "connections=3", 1)
	if _, err := LoadProfile(writeProfile(t, bad2)); err == nil {
		t.Fatal("G1 要求全员在线：connections≠成员数应拒绝")
	}
}

// R06-3：校准运行显式标记——缩短 phase/非 256B 只在 calibrationRun=true 时允许，且报告要携带标记
func TestProfileR06CalibrationRun(t *testing.T) {
	s := strings.Replace(validM1Profile, "steadySec=300", "steadySec=20", 1) // 基座已含 calibrationRun=true
	p, err := LoadProfile(writeProfile(t, s))
	if err != nil {
		t.Fatalf("校准运行允许缩短 phase: %v", err)
	}
	if !p.CalibrationRun {
		t.Fatal("calibrationRun 应生效并进入报告")
	}
	// 非 256B 仅校准允许（显式去掉校准标记构造正式运行）
	s2 := strings.Replace(validM1Profile, "messageSizeBytes=256", "messageSizeBytes=512", 1)
	s2 = strings.Replace(s2, "calibrationRun=true", "calibrationRun=false", 1)
	if _, err := LoadProfile(writeProfile(t, s2)); err == nil {
		t.Fatal("正式运行消息尺寸必须 256B")
	}
	s2 = strings.Replace(s2, "calibrationRun=false", "calibrationRun=true", 1)
	if _, err := LoadProfile(writeProfile(t, s2)); err != nil {
		t.Fatalf("校准运行允许其他固定尺寸: %v", err)
	}
}

// R06-5：预计消息数不得真分配计划（纯算术，含溢出防护）
func TestProfileR06EstimateNoAllocation(t *testing.T) {
	s := strings.Replace(validM1Profile, "messageRatePerSec=100", "messageRatePerSec=100000", 1)
	s = strings.Replace(s, "maxPlanEntries=100000", "", 1)
	s += "maxPlanEntries=50000000\n" // 硬上界内放行（3300 万条），EstimatedPlanMessages 不得真分配
	p, err := LoadProfile(writeProfile(t, s))
	if err != nil {
		t.Fatal(err)
	}
	n := p.EstimatedPlanMessages()
	if n <= 0 {
		t.Fatalf("预计消息数应>0: %d", n)
	}
	// 溢出样例：2^31/s × 3600s —— 总数超 int 范围前应安全报错或钳制为预算拒绝
	s3 := strings.Replace(validM1Profile, "messageRatePerSec=100", "messageRatePerSec=2000000000", 1)
	s3 = strings.Replace(s3, "steadySec=300", "steadySec=3600", 1)
	if _, err := LoadProfile(writeProfile(t, s3)); err == nil {
		t.Fatal("溢出级速率×时长应在预算校验处拒绝")
	}
}
