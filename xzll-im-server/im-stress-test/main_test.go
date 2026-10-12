package main

import (
	"context"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"im-stress-test/internal"
)

// R07-3：CLI 层回归——preflight 的只读边界与入口分发。
// 证明方式：临时目录隔离（t.Chdir）观察副作用（不建运行目录/不读账号）+
// 退出码；不使用真实地址发起任何网络请求。

// -preflight 未搭配 -profile：必须在任何登录/WS/账号读取前拒绝，
// 即使携带了完整旧场景参数也不得进入旧路径（无 runs/ 目录副作用）。
func TestPreflightWithoutProfileRefusedBeforeAnything(t *testing.T) {
	t.Chdir(t.TempDir())
	code := run([]string{
		"-preflight",
		"-scenario=c2c", "-targets=192.168.1.131:10001", "-connections=2",
		"-accounts-csv=" + filepath.Join(t.TempDir(), "acc.csv"),
	})
	if code != exitConfigError {
		t.Fatalf("无 profile 的 -preflight 应以配置错误拒绝（exit %d），得到 %d", exitConfigError, code)
	}
	if _, err := os.Stat("runs"); err == nil {
		t.Fatal("拒绝路径不得创建运行目录（未进入旧场景登录/WS 路径）")
	}
}

// -preflight 搭配合法 profile：只读预检通过（exit 0），无任何运行副作用。
// 证明无网络：preflight 分支在 runProfileMode 内先于 RunScenario 返回，
// 且不创建 runs/<runId>/（运行目录只在正式运行创建）。
func TestPreflightWithProfileRunsOffline(t *testing.T) {
	t.Chdir(t.TempDir())
	acc := filepath.Join(t.TempDir(), "accounts.csv")
	if err := os.WriteFile(acc, []byte("username,password\nu1,pw\nu2,pw\nu3,pw\nu4,pw\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	prof := filepath.Join(t.TempDir(), "c1.properties")
	content := "specVersion=1\nscenarioId=c1\ntarget=192.168.1.101:8090\n" +
		"accountsFile=" + acc + "\nconnections=4\ncalibrationRun=true\n" +
		"warmupSec=0.2\nsteadySec=1\ndrainSec=0.1\ncleanupTimeoutSec=1\n"
	if err := os.WriteFile(prof, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	code := run([]string{"-preflight", "-profile=" + prof})
	if code != exitOK {
		t.Fatalf("合法 profile 的只读预检应通过（exit 0），得到 %d", code)
	}
	if _, err := os.Stat("runs"); err == nil {
		t.Fatal("preflight 不得创建运行目录（无运行副作用）")
	}
}

// preflight 搭配预算超限 profile：拒绝并返回保护退出码（R07-4 接线）。
func TestPreflightBudgetViolationExitPolicy(t *testing.T) {
	t.Chdir(t.TempDir())
	acc := filepath.Join(t.TempDir(), "accounts.csv")
	if err := os.WriteFile(acc, []byte("username,password\nu1,pw\nu2,pw\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	prof := filepath.Join(t.TempDir(), "m1.properties")
	content := "specVersion=1\nscenarioId=m1\ntarget=192.168.1.101:8090\n" +
		"accountsFile=" + acc + "\nconnections=2\ncalibrationRun=true\n" +
		"warmupSec=0\nsteadySec=1\ndrainSec=0.1\ncleanupTimeoutSec=1\n" +
		"messageRatePerSec=1000\nmaxPlanEntries=10\nmaxReplayEvents=20\n"
	if err := os.WriteFile(prof, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	code := run([]string{"-preflight", "-profile=" + prof})
	if code != exitPolicy {
		t.Fatalf("预算超限预检应以保护退出码拒绝（exit %d），得到 %d", exitPolicy, code)
	}
}

// 旧路径必填参数缺失：拒绝（不触发登录）。
func TestLegacyArgsMissingRefused(t *testing.T) {
	t.Chdir(t.TempDir())
	if code := run([]string{"-scenario=c2c"}); code != exitConfigError {
		t.Fatalf("旧路径参数缺失应拒绝（exit 1），得到 %d", code)
	}
	if _, err := os.Stat("runs"); err == nil {
		t.Fatal("参数缺失不得创建运行目录")
	}
}

// 违规 profile（connections>100）：保护策略退出码。
func TestProfileModePolicyViolationExitCode(t *testing.T) {
	t.Chdir(t.TempDir())
	prof := filepath.Join(t.TempDir(), "bad.properties")
	// ch08 十万连接阶段修正：c1@1000 已是合法档（10000 上限时代遗留），
	// 现用 m1@100002 超总时长上限触发同一保护退出码（profile 校验错误含"上限"→ exitPolicy）
	content := "specVersion=1\nscenarioId=m1\ntarget=192.168.1.101:8090\naccountsFile=/tmp/nope.csv\nconnections=100002\n"
	if err := os.WriteFile(prof, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	code := run([]string{"-profile=" + prof})
	if code != exitPolicy {
		t.Fatalf("connections 超上限应以保护退出码拒绝（exit 2），得到 %d", code)
	}
	_ = strings.TrimSpace // 保持 strings 引用（错误文案匹配在 run 内完成）
}

// ---- K0-B：profile 模式 /metrics 先于登录启动、退出回收端口 ----

// 合法 profile + 注入阻塞登录（零外部网络依赖）+ maxRunSec=2：
// 运行中 /metrics 可抓取（监听先于登录），运行结束后端口可复用（回收）。
func TestProfileModeMetricsListenerBeforeRun(t *testing.T) {
	if testing.Short() {
		t.Skip("长测试")
	}
	dir := t.TempDir()
	acc := filepath.Join(dir, "accounts.csv")
	if err := os.WriteFile(acc, []byte("username,password\nu1,pw\nu2,pw\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := ln.Addr().(*net.TCPAddr).Port
	ln.Close()
	addr := "127.0.0.1:" + strconv.Itoa(port)
	prof := filepath.Join(dir, "c1.properties")
	// 唯一 runId + 独立 resultsDir：运行身份守卫要求本轮目录尚不存在
	uniqueRunID := fmt.Sprintf("k0b-metrics-%d", time.Now().UnixNano())
	// 阶段预计（≈2.1s）须 ≤ maxRunSec=3（校验先于监听）；阻塞登录由 3s 实际时钟解除
	content := "specVersion=1\nscenarioId=c1\ntarget=192.168.1.101:8090\nauthBase=http://192.168.1.101:8090\n" +
		"accountsFile=" + acc + "\nconnections=2\nmaxRunSec=3\nmetricsAddr=" + addr + "\n" +
		"resultsDir=" + filepath.Join(dir, "runs") + "\n" +
		"warmupSec=0\nsteadySec=0.5\ndrainSec=0.1\ncleanupTimeoutSec=0.5\ncalibrationRun=true\n"
	if err := os.WriteFile(prof, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	done := make(chan int, 1)
	go func() {
		// 注入阻塞登录：只有 ctx（maxRunSec 实际时钟）能解除——确定性、零外部网络
		blocking := internal.RunnerDeps{
			Login: func(ctx context.Context, username, password string) (*internal.LoginResult, error) {
				<-ctx.Done()
				return nil, ctx.Err()
			},
		}
		done <- runProfileModeWithDeps(prof, false, uniqueRunID, "1", addr, &blocking)
	}()
	// 运行中轮询抓取：证明监听已在登录阻塞期间生效
	scraped := false
	deadline := time.Now().Add(2500 * time.Millisecond)
	for time.Now().Before(deadline) {
		resp, err := http.Get("http://" + addr + "/metrics")
		if err == nil {
			io.Copy(io.Discard, resp.Body)
			resp.Body.Close()
			scraped = resp.StatusCode == 200
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	code := <-done
	if !scraped {
		t.Fatal("运行期间 /metrics 应可抓取（监听先于登录）")
	}
	if code == exitOK {
		t.Fatalf("阻塞登录被 maxRunSec 打断应非零退出，得到 %d", code)
	}
	// 退出后端口回收：可再次绑定
	ln2, err := net.Listen("tcp", addr)
	if err != nil {
		t.Fatalf("退出后端口应回收: %v", err)
	}
	ln2.Close()
}

// ---- K0-B 必修 6：preflight 零监听；绑定失败先于登录 ----

// preflight 完成后 metricsAddr 从未被绑定（可立即成功 bind 证明零监听）。
func TestPreflightDoesNotListen(t *testing.T) {
	dir := t.TempDir()
	acc := filepath.Join(dir, "accounts.csv")
	if err := os.WriteFile(acc, []byte("username,password\nu1,pw\nu2,pw\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	ln, _ := net.Listen("tcp", "127.0.0.1:0")
	port := ln.Addr().(*net.TCPAddr).Port
	ln.Close()
	addr := "127.0.0.1:" + strconv.Itoa(port)
	prof := filepath.Join(dir, "c1.properties")
	content := "specVersion=1\nscenarioId=c1\ntarget=192.168.1.101:8090\n" +
		"accountsFile=" + acc + "\nconnections=2\nmetricsAddr=" + addr + "\n" +
		"warmupSec=0\nsteadySec=1\ndrainSec=0.1\ncleanupTimeoutSec=1\ncalibrationRun=true\n"
	if err := os.WriteFile(prof, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	if code := run([]string{"-preflight", "-profile=" + prof}); code != exitOK {
		t.Fatalf("预检应通过，得到 %d", code)
	}
	ln2, err := net.Listen("tcp", addr) // 立即能 bind = preflight 从未监听
	if err != nil {
		t.Fatalf("preflight 后端口应空闲（零监听）: %v", err)
	}
	ln2.Close()
}

// metricsAddr 绑定失败（端口被占）先于任何登录：同步非零退出，登录零调用。
func TestProfileMetricsBindFailBeforeLogin(t *testing.T) {
	dir := t.TempDir()
	acc := filepath.Join(dir, "accounts.csv")
	if err := os.WriteFile(acc, []byte("username,password\nu1,pw\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	// 占用端口
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	addr := ln.Addr().String()
	prof := filepath.Join(dir, "c1.properties")
	content := "specVersion=1\nscenarioId=c1\ntarget=192.168.1.101:8090\n" +
		"accountsFile=" + acc + "\nconnections=2\nmetricsAddr=" + addr + "\n" +
		"warmupSec=0\nsteadySec=1\ndrainSec=0.1\ncleanupTimeoutSec=1\ncalibrationRun=true\n"
	if err := os.WriteFile(prof, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	loginCalled := false
	deps := internal.RunnerDeps{
		Login: func(ctx context.Context, username, password string) (*internal.LoginResult, error) {
			loginCalled = true
			return &internal.LoginResult{Token: "t", UID: 1}, nil
		},
	}
	code := runProfileModeWithDeps(prof, false, "run-bindfail", "1", addr, &deps)
	if code != exitConfigError {
		t.Fatalf("绑定失败应同步非零退出（exit %d），得到 %d", exitConfigError, code)
	}
	if loginCalled {
		t.Fatal("绑定失败必须先于登录（登录不得被调用）")
	}
}
