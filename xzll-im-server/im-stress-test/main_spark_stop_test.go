package main

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"testing"
	"time"
)

func runPressureHarness(t *testing.T, profileContent string, extraArgs ...string) (int, []string, string) {
	t.Helper()

	cwd, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	root := t.TempDir()
	scriptsDir := filepath.Join(root, "scripts")
	binDir := filepath.Join(root, "bin")
	if err := os.MkdirAll(scriptsDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(binDir, 0o755); err != nil {
		t.Fatal(err)
	}

	profile := filepath.Join(root, "profile.properties")
	if err := os.WriteFile(profile, []byte(profileContent), 0o644); err != nil {
		t.Fatal(err)
	}

	fakeBinary := filepath.Join(binDir, "im-stress-test")
	fakeScript := "#!/usr/bin/env bash\nprintf '%s ' \"$@\"\n"
	if err := os.WriteFile(fakeBinary, []byte(fakeScript), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(fakeBinary, 0o755); err != nil {
		t.Fatal(err)
	}

	if err := os.Symlink(filepath.Join(cwd, "scripts", "run-pressure.sh"), filepath.Join(scriptsDir, "run-pressure.sh")); err != nil {
		t.Fatal(err)
	}

	// 固定秒级时间，确定性验证并发/连续启动不会复用自动 runId。
	if err := os.WriteFile(filepath.Join(binDir, "date"), []byte("#!/bin/sh\nprintf '20260907-160000\\n'\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	cmdArgs := append([]string{filepath.Join(scriptsDir, "run-pressure.sh"), "--profile", profile}, extraArgs...)
	cmd := exec.Command("bash", cmdArgs...)
	cmd.Env = append(os.Environ(), "PATH="+binDir+string(os.PathListSeparator)+os.Getenv("PATH"))
	out, err := cmd.CombinedOutput()
	code := 0
	if err != nil {
		if ee, ok := err.(*exec.ExitError); ok {
			code = ee.ExitCode()
		} else {
			t.Fatalf("run-pressure 执行失败: %v: %s", err, out)
		}
	}

	payload := strings.TrimSpace(string(out))
	if payload == "" {
		t.Fatalf("run-pressure 未向 fake 二进制传参，输出: %s", out)
	}
	return code, strings.Fields(payload), string(out)
}

func argValue(args []string, key string) (string, bool) {
	for i := 0; i < len(args); i++ {
		if args[i] == key {
			if i+1 >= len(args) {
				return "", false
			}
			return args[i+1], true
		}
	}
	return "", false
}

func TestRunPressureAutoRunIdIsForwarded(t *testing.T) {
	code, args, _ := runPressureHarness(t, "scenarioId=c1\nconnections=7\n")
	if code != 0 {
		t.Fatalf("run-pressure 自动启动应成功（exit 0），得到 %d", code)
	}
	runID, ok := argValue(args, "-run-id")
	if !ok || runID == "" {
		t.Fatalf("run-pressure 应默认生成并透传 run-id，实际参数: %v", args)
	}
	if !regexp.MustCompile(`^20260907-160000-c1-c7-p[1-9][0-9]*$`).MatchString(runID) {
		t.Fatalf("生成的自动 runId 不符合约定格式 c1-c7，当前=%q", runID)
	}
}

func TestRunPressureExplicitRunIdIsForwarded(t *testing.T) {
	code, args, _ := runPressureHarness(t, "scenarioId=group\nconnections=3\n", "--run-id", "explicit-run-1")
	if code != 0 {
		t.Fatalf("run-pressure 显式 run-id 启动应成功（exit 0），得到 %d", code)
	}
	runID, ok := argValue(args, "-run-id")
	if !ok || runID != "explicit-run-1" {
		t.Fatalf("run-pressure 显式 run-id 未透传，实际参数: %v", args)
	}
}

func TestStopPressureExpiredIdentityFileRefused(t *testing.T) {
	if err := exec.Command("sh", "-c", "/bin/ps -p 1 >/dev/null 2>&1").Run(); err != nil {
		t.Skip("/bin/ps 被当前运行环境拦截，无法稳定验证 stop-pressure 的进程身份分支")
	}

	results := t.TempDir()
	cmd, done := spawnNative(t, "im-stress-test")
	pid := cmd.Process.Pid
	writePidFile(t, results, "run-expired", pid, "Mon Jan  1 00:00:00 2000")

	_ = cmd.Process.Kill()
	<-done
	deadline := time.Now().Add(2 * time.Second)
	for alive(pid) && time.Now().Before(deadline) {
		time.Sleep(50 * time.Millisecond)
	}

	code, out := runStop(t, results, "run-expired")
	if code == 0 {
		t.Fatalf("过期 identity 文件应拒绝停止，得到 exit=%d out=%s", code, out)
	}
	if !strings.Contains(out, "身份过期") {
		t.Fatalf("应识别为身份过期并输出拒绝原因，实际: %s", out)
	}
	// 误停风险：确保目标进程未被再次处理
	if alive(pid) {
		t.Fatal("过期 identity 文件应拒绝停止，不应对当前进程发送 SIGTERM")
	}
}

func TestRunPressureSameSecondAutoIDsDiffer(t *testing.T) {
	_, first, _ := runPressureHarness(t, "scenarioId=c1\nconnections=7\n")
	_, second, _ := runPressureHarness(t, "scenarioId=c1\nconnections=7\n")
	a, _ := argValue(first, "-run-id")
	b, _ := argValue(second, "-run-id")
	if a == b {
		t.Fatalf("同一秒两次启动不得复用 runId: %q", a)
	}
}

func TestProfileRunDoesNotOverwriteExistingRun(t *testing.T) {
	root := t.TempDir()
	runDir := filepath.Join(root, "runs", "run-existing")
	if err := os.MkdirAll(runDir, 0o755); err != nil {
		t.Fatal(err)
	}
	pidFile := filepath.Join(runDir, "pressure.pid")
	original := "existing run identity\n"
	if err := os.WriteFile(pidFile, []byte(original), 0o600); err != nil {
		t.Fatal(err)
	}
	profile := filepath.Join(root, "profile.properties")
	// 不存在的测试账号路径保证旧实现也会在任何网络调用前失败。
	body := fmt.Sprintf("specVersion=1\nscenarioId=c1\ntarget=192.168.1.101:8090\naccountsFile=%s\nresultsDir=%s\nconnections=1\ncalibrationRun=true\n", filepath.Join(root, "absent.csv"), filepath.Join(root, "runs"))
	if err := os.WriteFile(profile, []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
	if code := run([]string{"-profile", profile, "-run-id", "run-existing"}); code != exitConfigError {
		t.Fatalf("重复 runId 应拒绝: %d", code)
	}
	data, err := os.ReadFile(pidFile)
	if err != nil || string(data) != original {
		t.Fatalf("已有身份记录被覆盖或删除: data=%q err=%v", data, err)
	}
	if _, err := os.Stat(filepath.Join(runDir, "summary.json")); !os.IsNotExist(err) {
		t.Fatal("拒绝重复 runId 不得运行或重写报告")
	}
}

func TestRunIdentityRecordsCurrentProcess(t *testing.T) {
	results := t.TempDir()
	runDir, err := createRunIdentity(results, "native-record")
	if err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(filepath.Join(runDir, "pressure.pid"))
	if err != nil {
		t.Fatal(err)
	}
	lines := strings.Split(strings.TrimSuffix(string(data), "\n"), "\n")
	if len(lines) != 4 || lines[0] != strconv.Itoa(os.Getpid()) || lines[1] != "native-record" || lines[2] != lstartOf(t, os.Getpid()) || lines[3] != executableOf(t, os.Getpid()) {
		t.Fatalf("身份记录不是当前进程的精确四字段: %q", lines)
	}
	info, err := os.Stat(filepath.Join(runDir, "pressure.pid"))
	if err != nil || info.Mode().Perm() != 0o600 {
		t.Fatalf("身份文件应仅运行用户读写: info=%v err=%v", info, err)
	}
	if _, err := createRunIdentity(results, "native-record"); err == nil {
		t.Fatal("同一runId不能重复取得所有权")
	}
	after, err := os.ReadFile(filepath.Join(runDir, "pressure.pid"))
	if err != nil || string(after) != string(data) {
		t.Fatal("拒绝重复runId不得改变已有记录")
	}
}

func TestRunIdentityRefusesMissingStartAndInvalidRunID(t *testing.T) {
	for _, id := range []string{"", ".", "..", "../another", "two\nlines"} {
		if _, err := createRunIdentity(t.TempDir(), id); err == nil {
			t.Fatalf("拒绝非法runId %q", id)
		}
	}
	path := t.TempDir()
	if err := os.WriteFile(filepath.Join(path, "ps"), []byte("#!/bin/sh\nexit 1\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", path)
	results := filepath.Join(t.TempDir(), "runs")
	if _, err := createRunIdentity(results, "no-start"); err == nil {
		t.Fatal("读取启动身份失败必须拒绝运行")
	}
	if _, err := os.Stat(results); !os.IsNotExist(err) {
		t.Fatal("身份不可用不得创建运行产物")
	}
}
