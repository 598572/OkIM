package dataprep

// C1-100-A round2 收口（job_bb8f44ff4d13 三项）：
//   P1 默认模式缺 membersOut 必须在 LoadInput 阶段零 HTTP 拒绝（不得真实 HTTP 后才失败）；
//   P2 输出已存在但权限放宽（0644）→ 即使内容一致也必须拒绝（0600 契约），不覆盖不删除；
//   交叉验证：100 账号 accounts-only CSV 必须被真实 LoadProfile/Preflight 消费。

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"im-stress-test/internal"
)

// P1：默认模式（缺省 mode）缺 membersOut —— LoadInput 必须拒绝（零 HTTP），
// Run 不得发出任何请求。
func TestDefaultModeRequiresMembersOutBeforeAnyHTTP(t *testing.T) {
	testKey(t)
	srv, f := startFake(t)
	dir := t.TempDir()
	in := writeInput(t, dir, srv, func(in *Input) {
		in.MembersOut = "" // 默认完整模式缺成员路径
	})
	if _, err := LoadInput(writeInputFile(t, in)); err == nil {
		t.Fatal("默认模式缺 membersOut 必须在 LoadInput 拒绝（当前实现放行到 HTTP 后才失败）")
	}
	if _, err := Run(in, testHosts, quietLog); err == nil {
		t.Fatal("Run 应拒绝默认模式缺 membersOut")
	}
	if f.reg() != 0 || f.logins() != 0 || f.creates() != 0 {
		t.Fatalf("拒绝必须发生在任何 HTTP 之前: reg=%d login=%d creates=%d", f.reg(), f.logins(), f.creates())
	}
}

// P2：已有输出被放宽权限（0644）时，即使内容一致也必须拒绝；
// 0600 同内容保持幂等；异内容仍拒绝（不覆盖、不删除）。
func TestWriteIfCompatibleRejectsLoosePermsOnExisting(t *testing.T) {
	testKey(t)
	srv, _ := startFake(t)
	dir := t.TempDir()
	in := accountsOnlyInput(t, dir, srv, 2, nil)
	if _, err := Run(in, testHosts, quietLog); err != nil {
		t.Fatalf("首轮失败: %v", err)
	}
	csvPath := in.AccountsOut
	orig, err := os.ReadFile(csvPath)
	if err != nil {
		t.Fatal(err)
	}

	// 同内容 + 0644：拒绝
	if err := os.Chmod(csvPath, 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := Run(in, testHosts, quietLog); err == nil || !strings.Contains(err.Error(), "0600") {
		t.Fatalf("同内容 0644 输出必须被拒绝，得到: %v", err)
	}
	if got, _ := os.ReadFile(csvPath); string(got) != string(orig) {
		t.Fatal("拒绝路径不得改动既有文件")
	}

	// 恢复 0600：幂等继续
	if err := os.Chmod(csvPath, 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := Run(in, testHosts, quietLog); err != nil {
		t.Fatalf("0600 同内容应幂等通过: %v", err)
	}

	// 异内容（0600）：仍拒绝且不覆盖
	if err := os.WriteFile(csvPath, []byte("username,password\nother,x\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := Run(in, testHosts, quietLog); err == nil || !strings.Contains(err.Error(), "拒绝覆盖") {
		t.Fatalf("异内容应拒绝覆盖，得到: %v", err)
	}
	if err := os.WriteFile(csvPath, orig, 0o600); err != nil {
		t.Fatal(err)
	}
}

// 交叉验证：100 账号 accounts-only 输出的 CSV 必须被真实 LoadProfile/Preflight 消费
//（C1 形态：仅连接、无消息、100 连接）。
func TestAccountsOnly100CSVConsumedByProfileLoader(t *testing.T) {
	testKey(t)
	srv, _ := startFake(t)
	in := accountsOnlyInput(t, t.TempDir(), srv, 100, nil)
	if _, err := Run(in, testHosts, quietLog); err != nil {
		t.Fatalf("accounts-only 100 准备失败: %v", err)
	}
	profile := fmt.Sprintf(`
specVersion=1
scenarioId=c1
clientModel=delivery-only
target=192.168.1.101:8090
authBase=http://192.168.1.101:8090
accountsFile=%s
connections=100
rampUpPerSec=3
messageSizeBytes=256
messageRatePerSec=0
warmupSec=60
steadySec=300
drainSec=60
cleanupTimeoutSec=60
resultsDir=runs
maxReplayEvents=100000
maxPlanEntries=100000
calibrationRun=true
metricsAddr=:19000
maxRunSec=600
`, in.AccountsOut)
	profPath := filepath.Join(t.TempDir(), "c1.properties")
	if err := os.WriteFile(profPath, []byte(profile), 0o600); err != nil {
		t.Fatal(err)
	}
	prof, err := internal.LoadProfile(profPath)
	if err != nil {
		t.Fatalf("真实 LoadProfile 必须能消费 100 账号 CSV: %v", err)
	}
	if prof.Connections != 100 {
		t.Fatalf("connections 应为 100，得到 %d", prof.Connections)
	}
	pf := internal.Preflight(prof)
	if pf.Err != nil {
		t.Fatalf("真实 Preflight 必须通过: %v", pf.Err)
	}
}
