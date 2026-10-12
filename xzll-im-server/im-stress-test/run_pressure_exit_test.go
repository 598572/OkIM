package main

import (
	"bytes"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"
)

// round4 收口（api-k0-D-closeout-review.md 四项）：
//   1. wrapper TERM 后按 trap 中断标志再次 wait 取 child 真实码（不用 kill -0）；
//   2. 退出证据独占：状态固定 sibling <resultsDir>/<runId>.exit-status（真实 Go
//      退出删除 pressure.pid 后的正常落点），noclobber 原子认领，已有同 runId
//      运行目录/退出记录一律拒绝且原证据不变；父 resultsDir 缺失时也能安全记录；
//   3. fake child 重定向继承的 stdout/stderr（防 Go cmd.Wait 等管道代替 wrapper
//      等待）；wrapper TERM 断言 exit-status 不早于清理标记、Wait 有限时、失败回收 child；
//   4. fake 用普通 mkdir（非 -p）模拟 Go 独占创建，能暴露 wrapper 提前占用 runDir。

type exitHarness struct {
	root    string
	results string // resultsDir（默认 <root>/runs；用例可改为尚不存在的嵌套路径）
	binLog  string
	pidFile string
	ready   string
	marker  string
	profile string
}

func setupExitHarnessAt(t *testing.T, resultsRel string, preBody, mainBody string) *exitHarness {
	t.Helper()
	cwd, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	h := &exitHarness{root: t.TempDir()}
	h.results = filepath.Join(h.root, resultsRel)
	scriptsDir := filepath.Join(h.root, "scripts")
	binDir := filepath.Join(h.root, "bin")
	for _, d := range []string{scriptsDir, binDir} {
		if err := os.MkdirAll(d, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	// resultsDir 存在性语义按用例需要：默认（round4 review 语义）父 runs 已存在；
	// 传 resultsRel 嵌套路径时只建其父，resultsDir 本身留给 wrapper/Go 创建。
	if resultsRel == "runs" {
		if err := os.MkdirAll(h.results, 0o755); err != nil {
			t.Fatal(err)
		}
	} else if err := os.MkdirAll(filepath.Dir(h.results), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(filepath.Join(cwd, "scripts", "run-pressure.sh"), filepath.Join(scriptsDir, "run-pressure.sh")); err != nil {
		t.Fatal(err)
	}
	h.binLog = filepath.Join(h.root, "bin-invocation.log")
	h.pidFile = filepath.Join(h.root, "fake-child.pid")
	h.ready = filepath.Join(h.root, "fake-child.ready")
	h.marker = filepath.Join(h.root, "fake-child.cleaned")
	h.profile = filepath.Join(h.root, "profile.properties")
	body := fmt.Sprintf("specVersion=1\nscenarioId=c1\nconnections=1\ntarget=192.168.1.101:8090\nauthBase=http://192.168.1.101:8090\naccountsFile=%s\nresultsDir=%s\n",
		filepath.Join(h.root, "absent.csv"), h.results)
	if err := os.WriteFile(h.profile, []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
	h.installFake(t, preBody, mainBody)
	return h
}

func setupExitHarness(t *testing.T, preBody, mainBody string) *exitHarness {
	return setupExitHarnessAt(t, "runs", preBody, mainBody)
}

func (h *exitHarness) installFake(t *testing.T, preBody, mainBody string) {
	t.Helper()
	// fake：先脱离继承的 stdout/stderr（防 Go cmd.Wait 等管道代替 wrapper 等待）
	// → 记录 argv → 可选 pre 正文（可在建目录前退出）→ 按 profile 的 resultsDir
	// 普通 mkdir（非 -p，模拟 Go 独占创建，父目录必须已存在）→ 写 pressure.pid
	// 四行身份 → 自定义 main 正文。
	fake := fmt.Sprintf(`#!/usr/bin/env bash
exec >/dev/null 2>&1
printf '%%s\n' "$*" >> %q
prof=""; runid=""; prev=""
for a in "$@"; do
  if [ "$prev" = "-run-id" ]; then runid="$a"; fi
  if [ "$prev" = "-profile" ]; then prof="$a"; fi
  prev="$a"
done
%s
if [ -n "$runid" ] && [ -n "$prof" ]; then
  rdir="$(awk -F= '/^[[:space:]]*resultsDir[[:space:]]*=/{gsub(/^[[:space:]]+|[[:space:]]+$/,"",$2);print $2;exit}' "$prof")"
  rdir="${rdir:-runs}"
  mkdir "$rdir/$runid" 2>/dev/null || exit 1
  printf '%%s\n%%s\n%%s\n%%s\n' "$$" "$runid" "fake lstart" "/fake/bin/im-stress-test" > "$rdir/$runid/pressure.pid"
fi
%s
`, h.binLog, preBody, mainBody)
	fakeBin := filepath.Join(h.root, "bin", "im-stress-test")
	if err := os.WriteFile(fakeBin, []byte(fake), 0o755); err != nil {
		t.Fatal(err)
	}
}

func (h *exitHarness) statusPath(runID string) string {
	return filepath.Join(h.results, runID+".exit-status")
}

func (h *exitHarness) run(t *testing.T, extraArgs ...string) (int, string) {
	t.Helper()
	cmd, buf := h.start(t, extraArgs...)
	err := cmd.Wait()
	out := buf.String()
	code := 0
	if err != nil {
		ee, ok := err.(*exec.ExitError)
		if !ok {
			t.Fatalf("run-pressure 执行失败: %v: %s", err, out)
		}
		code = ee.ExitCode()
		if code > 128 {
			t.Fatalf("wrapper 自身被信号杀死（status=%d）: %s", code, out)
		}
	}
	return code, out
}

func (h *exitHarness) start(t *testing.T, extraArgs ...string) (*exec.Cmd, *bytes.Buffer) {
	t.Helper()
	args := append([]string{"bash", filepath.Join(h.root, "scripts", "run-pressure.sh"), "--profile", h.profile}, extraArgs...)
	cmd := exec.Command(args[0], args[1:]...)
	var buf bytes.Buffer
	cmd.Stdout = &buf
	cmd.Stderr = &buf
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = cmd.Process.Kill(); _, _ = cmd.Process.Wait() })
	return cmd, &buf
}

func (h *exitHarness) invocation() string {
	data, err := os.ReadFile(h.binLog)
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(data))
}

func waitForFile(t *testing.T, path string, timeout time.Duration) {
	t.Helper()
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		if _, err := os.Stat(path); err == nil {
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatalf("文件未在期限内出现: %s", path)
}

func statusValue(t *testing.T, path, key string) string {
	t.Helper()
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("状态文件不可读: %s: %v", path, err)
	}
	for _, line := range strings.Split(string(data), "\n") {
		if v, ok := strings.CutPrefix(line, key+"="); ok {
			return strings.TrimSpace(v)
		}
	}
	t.Fatalf("状态文件缺少 %s: 内容=%q", key, string(data))
	return ""
}

// fake body：先装 trap（有界清理 0.5s→写完成标记→exit 3），再发布 PID/ready。
func termFakeBody(h *exitHarness) string {
	return fmt.Sprintf("trap 'sleep 0.5; : > %q; exit 3' TERM\necho $$ > %q\n: > %q\nwhile :; do sleep 0.1; done\n", h.marker, h.pidFile, h.ready)
}

// newExitHarnessForTerm 建 harness 后再装 TERM fake（body 依赖 harness 内路径）。
func newExitHarnessForTerm(t *testing.T) *exitHarness {
	t.Helper()
	h := setupExitHarness(t, "", "")
	h.installFake(t, "", termFakeBody(h))
	return h
}

// readFakePid 等 ready 出现后读取 fake child 的 PID。
func readFakePid(t *testing.T, h *exitHarness) int {
	t.Helper()
	waitForFile(t, h.ready, 5*time.Second)
	data, err := os.ReadFile(h.pidFile)
	if err != nil {
		t.Fatal(err)
	}
	pid, err := strconv.Atoi(strings.TrimSpace(string(data)))
	if err != nil || pid <= 0 {
		t.Fatalf("fake child PID 不可用: %q", string(data))
	}
	// 失败时也要回收 child，不留孤儿污染测试宿主。
	t.Cleanup(func() {
		if alive(pid) {
			_ = syscall.Kill(pid, syscall.SIGKILL)
		}
	})
	return pid
}

// waitWithDeadline 限时等待 wrapper 退出；超时杀 wrapper+child 并失败。
func waitWithDeadline(t *testing.T, cmd *exec.Cmd, childPid int, out *bytes.Buffer, d time.Duration) int {
	t.Helper()
	done := make(chan error, 1)
	go func() { done <- cmd.Wait() }()
	select {
	case err := <-done:
		ee, ok := err.(*exec.ExitError)
		if !ok {
			t.Fatalf("wrapper 等待失败: %v: %s", err, out.String())
		}
		return ee.ExitCode()
	case <-time.After(d):
		_ = cmd.Process.Kill()
		if childPid > 0 && alive(childPid) {
			_ = syscall.Kill(childPid, syscall.SIGKILL)
		}
		t.Fatalf("wrapper 未在 %v 内退出（已回收 wrapper 与 child）", d)
	}
	return -1
}

// child 0：wrapper 同码 0，sibling 状态文件完整（真实 Go 退出删除 pressure.pid
// 后的正常落点），child_pid 与 fake 身份文件首行一致。
func TestRunPressurePropagatesChildZeroAndRecordsStatus(t *testing.T) {
	h := setupExitHarness(t, "", "exit 0\n")
	code, out := h.run(t, "--run-id", "kd-ok")
	if code != 0 {
		t.Fatalf("child 退出 0 时 wrapper 应同码退出，得到 %d: %s", code, out)
	}
	sf := h.statusPath("kd-ok")
	if got := statusValue(t, sf, "exit_code"); got != "0" {
		t.Fatalf("状态文件应记录 child 真实退出码 0，得到 %q", got)
	}
	start, err := strconv.ParseInt(statusValue(t, sf, "start_epoch"), 10, 64)
	if err != nil {
		t.Fatalf("start_epoch 不可解析: %v", err)
	}
	end, err := strconv.ParseInt(statusValue(t, sf, "end_epoch"), 10, 64)
	if err != nil {
		t.Fatalf("end_epoch 不可解析: %v", err)
	}
	if end < start {
		t.Fatalf("结束时刻早于开始时刻: start=%d end=%d", start, end)
	}
	if statusValue(t, sf, "start_utc") == "" || statusValue(t, sf, "end_utc") == "" {
		t.Fatal("状态文件应同时记录可读的 start_utc/end_utc")
	}
	pidData, err := os.ReadFile(filepath.Join(h.results, "kd-ok", "pressure.pid"))
	if err != nil {
		t.Fatal(err)
	}
	recordedPid := strings.Split(string(pidData), "\n")[0]
	if statusValue(t, sf, "child_pid") != recordedPid {
		t.Fatalf("child_pid=%s 应与身份文件首行 %s 一致", statusValue(t, sf, "child_pid"), recordedPid)
	}
	if h.invocation() == "" {
		t.Fatal("wrapper 未调用压测二进制")
	}
}

// child 非零（完成但非 PASS=4）：wrapper 同码 4，状态如实记录。
func TestRunPressurePropagatesChildNonZero(t *testing.T) {
	h := setupExitHarness(t, "", "exit 4\n")
	code, out := h.run(t, "--run-id", "kd-nonpass")
	if code != 4 {
		t.Fatalf("child 退出 4 时 wrapper 应同码退出，得到 %d: %s", code, out)
	}
	if got := statusValue(t, h.statusPath("kd-nonpass"), "exit_code"); got != "4" {
		t.Fatalf("状态文件应记录 4，得到 %q", got)
	}
}

// 配置失败（pre 在建目录前 exit 2）且父 resultsDir 尚不存在：wrapper 同码 2，
// 并在该（新建的）父目录下安全落 sibling 状态，不建 runDir。
func TestRunPressureRecordsStatusWhenResultsDirMissing(t *testing.T) {
	h := setupExitHarnessAt(t, "runs-deep/nested", "exit 2\n", "")
	code, out := h.run(t, "--run-id", "kd-policy")
	if code != 2 {
		t.Fatalf("child 退出 2 时 wrapper 应同码退出，得到 %d: %s", code, out)
	}
	if _, err := os.Stat(filepath.Join(h.results, "kd-policy")); !os.IsNotExist(err) {
		t.Fatal("child 未建目录时 wrapper 不得创建运行目录")
	}
	if got := statusValue(t, h.statusPath("kd-policy"), "exit_code"); got != "2" {
		t.Fatalf("状态文件应记录 2，得到 %q", got)
	}
}

// 已有运行目录（Go 独占）：拒绝启动、不调用二进制、身份文件不变。
func TestRunPressureRefusesExistingRunDir(t *testing.T) {
	h := setupExitHarness(t, "", "exit 0\n")
	runDir := filepath.Join(h.results, "kd-existing")
	if err := os.MkdirAll(runDir, 0o755); err != nil {
		t.Fatal(err)
	}
	runDirPid := []byte("999\nkd-existing\nMon Jan  1 00:00:00 2000\n/absent/im-stress-test\n")
	if err := os.WriteFile(filepath.Join(runDir, "pressure.pid"), runDirPid, 0o600); err != nil {
		t.Fatal(err)
	}
	code, out := h.run(t, "--run-id", "kd-existing")
	if code == 0 {
		t.Fatalf("已有运行目录应拒绝启动: %s", out)
	}
	if h.invocation() != "" {
		t.Fatalf("拒绝时不得调用压测二进制，实际调用: %s", h.invocation())
	}
	if data, err := os.ReadFile(filepath.Join(runDir, "pressure.pid")); err != nil || string(data) != string(runDirPid) {
		t.Fatalf("已有运行目录身份文件被改动: data=%q err=%v", data, err)
	}
}

// 已有同 runId 退出记录（无运行目录）：拒绝复用、不调用二进制、原证据不变
// （普通重定向不得覆盖旧文件）。
func TestRunPressureRefusesExistingSiblingStatus(t *testing.T) {
	h := setupExitHarness(t, "", "exit 0\n")
	oldStatus := []byte("run_id=kd-existing\nstate=exited\nchild_pid=999\nexit_code=3\n")
	if err := os.WriteFile(h.statusPath("kd-existing"), oldStatus, 0o600); err != nil {
		t.Fatal(err)
	}
	code, out := h.run(t, "--run-id", "kd-existing")
	if code == 0 {
		t.Fatalf("已有退出记录应拒绝启动: %s", out)
	}
	if h.invocation() != "" {
		t.Fatalf("拒绝时不得调用压测二进制，实际调用: %s", h.invocation())
	}
	if data, err := os.ReadFile(h.statusPath("kd-existing")); err != nil || string(data) != string(oldStatus) {
		t.Fatalf("已有退出记录被覆盖: data=%q err=%v", data, err)
	}
}

// 定向停止路径：TERM 发给 child（pressure.pid 记录的 PID）。fake 先装 trap 再发布
// ready/PID，有界清理 0.5s 后 exit 3。断言：运行中状态文件已存在（state=running
// 认领）、wrapper 同码 3、exit-status 不早于清理标记、child 已收尸。
func TestRunPressurePropagatesTerminatedChildExitCode(t *testing.T) {
	h := newExitHarnessForTerm(t)
	done := make(chan struct{})
	var code int
	var out string
	go func() {
		code, out = h.run(t, "--run-id", "kd-term")
		close(done)
	}()
	childPid := readFakePid(t, h)
	// 运行中即应有原子认领的状态文件（不被普通重定向事后覆盖旧证据的语义）。
	runningStatus := h.statusPath("kd-term")
	waitForFile(t, runningStatus, 2*time.Second)
	if got := statusValue(t, runningStatus, "state"); got != "running" && got != "claimed" {
		t.Fatalf("运行中状态文件应处于 running/claimed，得到 %q", got)
	}
	if err := syscall.Kill(childPid, syscall.SIGTERM); err != nil {
		t.Fatalf("向 child 发 TERM 失败: %v", err)
	}
	select {
	case <-done:
	case <-time.After(10 * time.Second):
		t.Fatal("wrapper 未在 child 收到 TERM 后退出")
	}
	if code != 3 {
		t.Fatalf("child 按 CLI 约定以 3 退出时 wrapper 应同码 3，得到 %d: %s", code, out)
	}
	sf := h.statusPath("kd-term")
	if got := statusValue(t, sf, "exit_code"); got != "3" {
		t.Fatalf("状态文件应记录 3（ABORTED），得到 %q", got)
	}
	waitForFile(t, h.marker, 2*time.Second)
	if markerInfo, err := os.Stat(h.marker); err == nil {
		if sfInfo, err := os.Stat(sf); err != nil || sfInfo.ModTime().Before(markerInfo.ModTime()) {
			t.Fatalf("exit-status 应不早于清理完成标记（等到收尾再落盘）: err=%v", err)
		}
	} else {
		t.Fatal(err)
	}
	if alive(childPid) {
		t.Fatal("wrapper 退出后 child 仍存活（孤儿）")
	}
}

// wrapper 自身收到 TERM：转发 child、按中断标志再次 wait 取其真实码、
// exit-status 不早于清理标记、限时 Wait、失败回收 child、无孤儿。
func TestRunPressureForwardsOwnTermAndReapsChild(t *testing.T) {
	h := newExitHarnessForTerm(t)
	cmd, buf := h.start(t, "--run-id", "kd-wrapterm")
	childPid := readFakePid(t, h)
	if err := cmd.Process.Signal(syscall.SIGTERM); err != nil {
		t.Fatalf("向 wrapper 发 TERM 失败: %v", err)
	}
	code := waitWithDeadline(t, cmd, childPid, buf, 10*time.Second)
	if code > 128 {
		t.Fatalf("wrapper 应以 child 的退出码 3 正常退出，得到 %d: %s", code, buf.String())
	}
	if code != 3 {
		t.Fatalf("wrapper 收到 TERM 应转发并以 child 码 3 退出，得到 %d: %s", code, buf.String())
	}
	waitForFile(t, h.marker, 2*time.Second)
	sf := h.statusPath("kd-wrapterm")
	if got := statusValue(t, sf, "exit_code"); got != "3" {
		t.Fatalf("状态文件应记录 3，得到 %q", got)
	}
	if markerInfo, err := os.Stat(h.marker); err == nil {
		if sfInfo, err := os.Stat(sf); err != nil || sfInfo.ModTime().Before(markerInfo.ModTime()) {
			t.Fatalf("exit-status 应不早于清理完成标记: err=%v", err)
		}
	} else {
		t.Fatal(err)
	}
	if alive(childPid) {
		t.Fatal("wrapper 退出后 child 仍存活（孤儿）")
	}
}

// preflight 只读：精确 argv=-profile <path> -preflight（未进运行分支），
// 不建运行目录、不认领/不写任何退出状态文件。
func TestRunPressurePreflightSendsNoRun(t *testing.T) {
	h := setupExitHarness(t, "", "exit 0\n")
	code, out := h.run(t, "--preflight", "--run-id", "kd-preflight")
	if code != 0 {
		t.Fatalf("preflight 应成功返回，得到 %d: %s", code, out)
	}
	want := fmt.Sprintf("-profile %s -preflight", h.profile)
	if inv := h.invocation(); inv != want {
		t.Fatalf("preflight 必须以精确 argv 调用且不进运行分支\nwant=%q\ngot =%q", want, inv)
	}
	for _, p := range []string{
		filepath.Join(h.results, "kd-preflight"),
		filepath.Join(h.results, "kd-preflight", "exit-status"),
		h.statusPath("kd-preflight"),
	} {
		if _, err := os.Stat(p); !os.IsNotExist(err) {
			t.Fatalf("preflight 不得产生运行产物: %s", p)
		}
	}
}
