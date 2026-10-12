package main

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"
)

// R2-2/R3：stop-pressure.sh 准确停止——身份三重校验（runId 精确等值/二进制名/
// 启动时间），显式与自动生成 runId 均可停，误停一律拒绝。
// 只向本轮测试创建的受控 fake 进程发信号；不依赖 kill-all。

// spawnFake 使用真实命名的本地 sleep 二进制；argv0 改名不能证明可执行文件身份。
func spawnFake(t *testing.T, name string) int {
	t.Helper()
	cmd, _ := spawnNative(t, name)
	return cmd.Process.Pid
}

func startOwnedProcess(t *testing.T, cmd *exec.Cmd) <-chan error {
	t.Helper()
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	done := make(chan error, 1)
	go func() { done <- cmd.Wait(); close(done) }()
	t.Cleanup(func() {
		_ = cmd.Process.Kill()
		<-done
	})
	return done
}

func spawnNative(t *testing.T, name string) (*exec.Cmd, <-chan error) {
	t.Helper()
	sleepPath, err := exec.LookPath("sleep")
	if err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(sleepPath)
	if err != nil {
		t.Fatal(err)
	}
	binary := filepath.Join(t.TempDir(), name)
	if err := os.WriteFile(binary, data, 0o755); err != nil {
		t.Fatal(err)
	}
	cmd := exec.Command(binary, "600")
	return cmd, startOwnedProcess(t, cmd)
}

func executableOf(t *testing.T, pid int) string {
	t.Helper()
	var path string
	if runtime.GOOS == "linux" {
		var err error
		path, err = os.Readlink(fmt.Sprintf("/proc/%d/exe", pid))
		if err != nil {
			t.Fatal(err)
		}
	} else if runtime.GOOS == "darwin" {
		out, err := exec.Command("lsof", "-a", "-p", strconv.Itoa(pid), "-d", "txt", "-Fn").Output()
		if err != nil {
			t.Fatal(err)
		}
		for _, line := range strings.Split(string(out), "\n") {
			if strings.HasPrefix(line, "n") {
				path = strings.TrimPrefix(line, "n")
				break
			}
		}
	} else {
		t.Skip("进程身份验证仅支持 macOS/Linux")
	}
	if path == "" {
		t.Fatal("未找到进程的实际可执行文件")
	}
	realPath, err := filepath.EvalSymlinks(path)
	if err != nil {
		t.Fatal(err)
	}
	return realPath
}

func lstartOf(t *testing.T, pid int) string {
	t.Helper()
	cmd := exec.Command("ps", "-p", strconv.Itoa(pid), "-o", "lstart=")
	cmd.Env = append(os.Environ(), "LC_ALL=C")
	out, err := cmd.Output()
	if err != nil {
		t.Fatal(err)
	}
	return strings.TrimSpace(string(out))
}

func writePidFile(t *testing.T, resultsDir, runID string, pid int, start string) {
	t.Helper()
	dir := filepath.Join(resultsDir, runID)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	data := fmt.Sprintf("%d\n%s\n%s\n%s\n", pid, runID, start, executableOf(t, pid))
	if err := os.WriteFile(filepath.Join(dir, "pressure.pid"), []byte(data), 0o644); err != nil {
		t.Fatal(err)
	}
}

func runStop(t *testing.T, resultsDir, runID string) (int, string) {
	t.Helper()
	script := filepath.Join("scripts", "stop-pressure.sh")
	out, err := exec.Command("bash", script, "--run-id", runID, "--results-dir", resultsDir).CombinedOutput()
	code := 0
	if err != nil {
		if ee, ok := err.(*exec.ExitError); ok {
			code = ee.ExitCode()
		} else {
			t.Fatalf("执行脚本失败: %v: %s", err, out)
		}
	}
	return code, string(out)
}

func alive(pid int) bool { return exec.Command("kill", "-0", strconv.Itoa(pid)).Run() == nil }

// 显式与自动生成 runId（不在 argv 中）均可定向停止正确进程。
func TestStopPressureExactStopExplicitAndAutoRunId(t *testing.T) {
	results := t.TempDir()
	for _, runID := range []string{"run-explicit-1", "20260907-143000-c1-c4"} { // 显式 + 自动生成形态
		pid := spawnFake(t, "im-stress-test") // 自动 runId 不在 argv——身份靠 PID 文件
		writePidFile(t, results, runID, pid, lstartOf(t, pid))
		code, out := runStop(t, results, runID)
		if code != 0 || !strings.Contains(out, "已向") {
			t.Fatalf("%s: 应成功停止（exit 0），得到 exit=%d out=%s", runID, code, out)
		}
		deadline := time.Now().Add(3 * time.Second)
		for alive(pid) && time.Now().Before(deadline) {
			time.Sleep(50 * time.Millisecond)
		}
		if alive(pid) {
			t.Fatalf("%s: 进程 %d 应已退出", runID, pid)
		}
	}
}

// 错 runId（目录不存在）拒绝；目标进程不受影响。
func TestStopPressureWrongRunIdRefused(t *testing.T) {
	results := t.TempDir()
	pid := spawnFake(t, "im-stress-test")
	writePidFile(t, results, "run-a", pid, lstartOf(t, pid))
	code, _ := runStop(t, results, "run-b")
	if code != 1 {
		t.Fatalf("错 runId 应 exit 1，得到 %d", code)
	}
	if !alive(pid) {
		t.Fatal("错 runId 停止请求不得影响 run-a 的进程")
	}
}

// 子串碰撞：run-1 与 run-10 并存，停 run-1 只停 run-1。
func TestStopPressureSubstringCollisionIsolated(t *testing.T) {
	results := t.TempDir()
	pid1 := spawnFake(t, "im-stress-test")
	pid10 := spawnFake(t, "im-stress-test")
	writePidFile(t, results, "run-1", pid1, lstartOf(t, pid1))
	writePidFile(t, results, "run-10", pid10, lstartOf(t, pid10))
	code, _ := runStop(t, results, "run-1")
	if code != 0 {
		t.Fatalf("run-1 应成功停止，得到 exit=%d", code)
	}
	if !alive(pid10) {
		t.Fatal("子串碰撞：停 run-1 不得误停 run-10")
	}
}

// 正则符号 runId 按字面量处理：无该目录即拒绝。
func TestStopPressureRegexCharsRefused(t *testing.T) {
	results := t.TempDir()
	pid := spawnFake(t, "im-stress-test")
	writePidFile(t, results, "run-1", pid, lstartOf(t, pid))
	for _, bad := range []string{"run-.*", "run-^1$", "run-[0-9]+"} {
		code, _ := runStop(t, results, bad)
		if code != 1 {
			t.Fatalf("正则符号 runId %q 应按字面量拒绝（exit 1），得到 %d", bad, code)
		}
	}
	if !alive(pid) {
		t.Fatal("正则符号请求不得影响任何进程")
	}
}

// PID 复用两类拒绝：命令行不含二进制名；启动时间与记录不符。
func TestStopPressurePidReuseRefused(t *testing.T) {
	results := t.TempDir()
	// ① PID 指向无关进程（命令行无 im-stress-test）
	other := spawnFake(t, "plain-sleeper")
	writePidFile(t, results, "run-x", other, lstartOf(t, other))
	code, out := runStop(t, results, "run-x")
	if code != 1 || !strings.Contains(out, "可执行文件不是 im-stress-test") {
		t.Fatalf("PID 复用（无关进程）应拒绝：exit=%d out=%s", code, out)
	}
	if !alive(other) {
		t.Fatal("拒绝路径不得发信号")
	}
	// ② 启动时间不符（同命令行名但身份不同）
	fake := spawnFake(t, "im-stress-test")
	writePidFile(t, results, "run-y", fake, "Mon Jan  1 00:00:00 2001")
	code2, out2 := runStop(t, results, "run-y")
	if code2 != 1 || !strings.Contains(out2, "PID 复用") {
		t.Fatalf("启动时间不符应按 PID 复用拒绝：exit=%d out=%s", code2, out2)
	}
	if !alive(fake) {
		t.Fatal("拒绝路径不得发信号")
	}
}

// 旧格式 PID 文件（仅 PID 一行）拒绝并明示。
func TestStopPressureLegacyPidFileRefused(t *testing.T) {
	results := t.TempDir()
	pid := spawnFake(t, "im-stress-test")
	dir := filepath.Join(results, "run-old")
	os.MkdirAll(dir, 0o755)
	os.WriteFile(filepath.Join(dir, "pressure.pid"), []byte(fmt.Sprintf("%d\n", pid)), 0o644)
	code, out := runStop(t, results, "run-old")
	if code != 1 || !strings.Contains(out, "格式过旧") {
		t.Fatalf("旧格式 PID 文件应拒绝：exit=%d out=%s", code, out)
	}
	if !alive(pid) {
		t.Fatal("拒绝路径不得发信号")
	}
	_ = syscall.Kill
}

func TestStopPressureRejectsForgedArgv0(t *testing.T) {
	cmd := exec.Command("bash", "-c", "exec -a im-stress-test sleep 600")
	startOwnedProcess(t, cmd)
	results := t.TempDir()
	pid := cmd.Process.Pid
	writePidFile(t, results, "forged-argv0", pid, lstartOf(t, pid))
	code, out := runStop(t, results, "forged-argv0")
	if code != 1 || !alive(pid) {
		t.Fatalf("伪造 argv0 不得被停止: exit=%d alive=%v out=%s", code, alive(pid), out)
	}
}

func TestStopPressureTargetReceivesTERMAndOtherLives(t *testing.T) {
	cmd, done := spawnNative(t, "im-stress-test")
	other := spawnFake(t, "unrelated-sleeper")
	results := t.TempDir()
	pid := cmd.Process.Pid
	writePidFile(t, results, "owned-term", pid, lstartOf(t, pid))
	code, out := runStop(t, results, "owned-term")
	if code != 0 {
		t.Fatalf("停止失败: exit=%d out=%s", code, out)
	}
	select {
	case err := <-done:
		ee, ok := err.(*exec.ExitError)
		if !ok {
			t.Fatalf("应收到 SIGTERM: %v", err)
		}
		status, ok := ee.Sys().(syscall.WaitStatus)
		if !ok || !status.Signaled() || status.Signal() != syscall.SIGTERM {
			t.Fatalf("非 SIGTERM 退出: %v", err)
		}
	case <-time.After(time.Second):
		t.Fatal("未等待到目标退出")
	}
	if !alive(other) {
		t.Fatal("无关进程必须继续存活")
	}
	t.Log("目标已收到 SIGTERM；无关进程仍存活")
}

func TestStopPressureRecordedRunMismatchRefused(t *testing.T) {
	pid := spawnFake(t, "im-stress-test")
	results := t.TempDir()
	writePidFile(t, results, "run-a", pid, lstartOf(t, pid))
	if err := os.Rename(filepath.Join(results, "run-a"), filepath.Join(results, "run-b")); err != nil {
		t.Fatal(err)
	}
	code, out := runStop(t, results, "run-b")
	if code != 1 || !strings.Contains(out, "runId 记录不符") || !alive(pid) {
		t.Fatalf("错 run 记录不得发送信号: exit=%d out=%s", code, out)
	}
}

func TestStopPressureExecutablePathMismatchRefused(t *testing.T) {
	pid := spawnFake(t, "im-stress-test")
	results := t.TempDir()
	writePidFile(t, results, "wrong-exe", pid, lstartOf(t, pid))
	pidFile := filepath.Join(results, "wrong-exe", "pressure.pid")
	data, err := os.ReadFile(pidFile)
	if err != nil {
		t.Fatal(err)
	}
	lines := strings.Split(string(data), "\n")
	lines[3] = "/different-directory/im-stress-test"
	if err := os.WriteFile(pidFile, []byte(strings.Join(lines, "\n")), 0o600); err != nil {
		t.Fatal(err)
	}
	code, out := runStop(t, results, "wrong-exe")
	if code != 1 || !strings.Contains(out, "可执行文件与记录不符") || !alive(pid) {
		t.Fatalf("可执行文件错配不得发送信号: exit=%d out=%s", code, out)
	}
}

func TestStopPressureMissingLsofRefused(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("macOS lsof 依赖")
	}
	pid := spawnFake(t, "im-stress-test")
	results := t.TempDir()
	writePidFile(t, results, "no-lsof", pid, lstartOf(t, pid))
	path := t.TempDir()
	for _, name := range []string{"bash", "dirname", "sed", "uname"} {
		real, err := exec.LookPath(name)
		if err != nil {
			t.Fatal(err)
		}
		if err := os.Symlink(real, filepath.Join(path, name)); err != nil {
			t.Fatal(err)
		}
	}
	cmd := exec.Command("bash", "scripts/stop-pressure.sh", "--run-id", "no-lsof", "--results-dir", results)
	cmd.Env = append(os.Environ(), "PATH="+path)
	out, err := cmd.CombinedOutput()
	if err == nil || !strings.Contains(string(out), "缺少 lsof") || !alive(pid) {
		t.Fatalf("缺少依赖不得发送信号: err=%v out=%s", err, out)
	}
}
