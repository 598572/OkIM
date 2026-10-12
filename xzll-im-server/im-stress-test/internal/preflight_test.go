package internal

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// R06-5：preflight 只读校验（不登录、不建连、无网络依赖），fixture 文件验证。
func goodProfileForPreflight(t *testing.T, accountsPath string) *Profile {
	t.Helper()
	return &Profile{
		SpecVersion: "1", ScenarioID: "m1", ClientModel: "delivery-only",
		Target: "192.168.1.101:8090", AuthBase: "http://192.168.1.101:8090",
		AccountsFile: accountsPath,
		Connections: 4, RampUpPerSec: 4,
		MessageSizeBytes: 256, MessageRatePerSec: 10,
		Warmup: 0, Steady: 60e9, Drain: 1e9, CleanupTimeout: 2e9, // Steady 60s
		AckTimeout: 10e9, Heartbeat: 25e9,
		C2CPerConnInflight: 32, GroupSenders: 2, GroupID: 1,
		ResultsDir: "runs", MaxReplayEvents: 1_000_000, MaxPlanEntries: 100_000,
		CalibrationRun: true, SLO: DefaultSLO(),
	}
}

func TestPreflightOK(t *testing.T) {
	acc := writeAccounts(t, 6)
	res := Preflight(goodProfileForPreflight(t, acc))
	if res.Err != nil {
		t.Fatalf("preflight 应通过: %v", res.Err)
	}
	if res.EstimatedMessages != 10*60 { // 10/s × 60s
		t.Fatalf("预计消息数不符: %d", res.EstimatedMessages)
	}
	if res.EstimatedEvents <= res.EstimatedMessages {
		t.Fatalf("事件规模应大于消息数（含接收侧）: %d", res.EstimatedEvents)
	}
}

func TestPreflightAccountsProblems(t *testing.T) {
	// 账号文件缺失
	res := Preflight(goodProfileForPreflight(t, filepath.Join(t.TempDir(), "nope.csv")))
	if res.Err == nil || !strings.Contains(res.Err.Error(), "ACCOUNTS_CSV") && !strings.Contains(res.Err.Error(), "不可读") {
		t.Fatalf("账号文件缺失应拒绝: %v", res.Err)
	}
	// 数量不足
	dir := t.TempDir()
	acc := filepath.Join(dir, "few.csv")
	os.WriteFile(acc, []byte("username,password\nu1,pw\nu2,pw\n"), 0o600)
	res2 := Preflight(goodProfileForPreflight(t, acc))
	if res2.Err == nil || !strings.Contains(res2.Err.Error(), "不足") {
		t.Fatalf("账号数量不足应拒绝: %v", res2.Err)
	}
	// 重复用户名
	dup := filepath.Join(dir, "dup.csv")
	os.WriteFile(dup, []byte("username,password\nu1,pw\nu1,pw\nu2,pw\nu3,pw\n"), 0o600)
	res3 := Preflight(goodProfileForPreflight(t, dup))
	if res3.Err == nil {
		t.Fatal("重复用户名应拒绝")
	}
}

// preflight 结构上不可能发起网络（无登录/拨号依赖注入点）；以无网络调用断言：
// 目标指向不存在的地址，preflight 仍应只做文件校验并成功返回，不产生连接错误。
func TestPreflightNoNetwork(t *testing.T) {
	p := goodProfileForPreflight(t, writeAccounts(t, 4))
	p.Target = "192.168.1.131:10001" // 白名单内但本轮不触碰
	res := Preflight(p)
	if res.Err != nil {
		t.Fatalf("preflight 不应有网络副作用导致的错误: %v", res.Err)
	}
}
