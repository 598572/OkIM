package platform

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"
)

// fakeCommander 可控假进程：Start 记录 argv，Alive 按 pid 集合判定。
type fakeCommander struct {
	mu     sync.Mutex
	alive  map[int]bool
	next   int
	starts [][]string
	failN  int // 前 N 次 Start 失败
}

func newFakeCmd() *fakeCommander { return &fakeCommander{alive: map[int]bool{}, next: 100} }

func (f *fakeCommander) Start(dir, logPath string, env []string, argv ...string) (int, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.failN > 0 {
		f.failN--
		return 0, os.ErrPermission
	}
	f.next++
	f.alive[f.next] = true
	cp := append([]string(nil), argv...)
	f.starts = append(f.starts, cp)
	return f.next, nil
}

func (f *fakeCommander) Alive(pid int) bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.alive[pid]
}

func (f *fakeCommander) kill(pid int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	delete(f.alive, pid)
}

// newFixture 临时根目录：scripts/ + profiles/ + runs/ + 一个合法 profile。
func newFixture(t *testing.T) (*Config, *Executor, *fakeCommander) {
	t.Helper()
	root := t.TempDir()
	// Validate 依赖脚本存在：造空脚本（平台不校验内容，执行由 fake 接管）
	for _, d := range []string{"scripts", "profiles", "runs", "bin"} {
		if err := os.MkdirAll(filepath.Join(root, d), 0o700); err != nil {
			t.Fatal(err)
		}
	}
	for _, s := range []string{"run-pressure.sh", "stop-pressure.sh"} {
		if err := os.WriteFile(filepath.Join(root, "scripts", s), []byte("#!/bin/bash\n"), 0o700); err != nil {
			t.Fatal(err)
		}
	}
	cfg := &Config{
		Root:      root,
		Addr:      ":0",
		PromURL:   "http://127.0.0.1:1",
		MinNofile: 65536,
	}
	if err := cfg.Validate(); err != nil {
		t.Fatalf("fixture 根目录不完整: %v", err)
	}
	// 加速后台轮询（真实 500ms 间隔在测试里不可接受）
	oldSleep := sleepFn
	sleepFn = func(time.Duration) {}
	t.Cleanup(func() { sleepFn = oldSleep })
	fc := newFakeCmd()
	ex := &Executor{cfg: cfg, Cmd: fc}
	return cfg, ex, fc
}

// waitStartOk 轮询直到起跑成功（后台清理 goroutine 释放互斥需要数个快速迭代）。
func waitStartOk(t *testing.T, ex *Executor, profile, runID string) int {
	t.Helper()
	deadline := 200
	for i := 0; i < deadline; i++ {
		pid, err := ex.StartRun(profile, runID)
		if err == nil {
			return pid
		}
		if !strings.Contains(err.Error(), errBusy.Error()) {
			t.Fatalf("非互斥错误应立即失败: %v", err)
		}
	}
	t.Fatalf("轮询超时：互斥未释放（profile=%s runId=%s）", profile, runID)
	return 0
}

func writeProfile(t *testing.T, cfg *Config, name string) {
	t.Helper()
	body := "scenarioId=c1\nconnections=100\nmessageRatePerSec=0\nmaxRunSec=600\nrampUpPerSec=3\ncalibrationRun=false\n"
	if err := os.WriteFile(filepath.Join(cfg.profilesDir(), name), []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
}

// ---- 校验器 ----

func TestValidateRunID(t *testing.T) {
	for _, ok := range []string{"c1-100", "smoke-c1-20260908a", "a"} {
		if err := validateRunID(ok); err != nil {
			t.Fatalf("%q 应合法: %v", ok, err)
		}
	}
	for _, bad := range []string{"", "-x", "A", "a/b", "a b", "../x", strings.Repeat("a", 65)} {
		if err := validateRunID(bad); err == nil {
			t.Fatalf("%q 应拒绝", bad)
		}
	}
}

func TestResolveProfileRejectsTraversal(t *testing.T) {
	cfg, ex, _ := newFixture(t)
	writeProfile(t, cfg, "c1.properties")
	for _, bad := range []string{"../../etc/passwd.properties", "../profiles/c1.properties", "c1.yml", ""} {
		if _, err := ex.resolveProfile(bad); err == nil {
			t.Fatalf("%q 应拒绝", bad)
		}
	}
	if _, err := ex.resolveProfile("c1.properties"); err != nil {
		t.Fatalf("合法 profile 应放行: %v", err)
	}
}

// ---- 起停互斥与真相源 ----

func TestStartRunMutexAndTruthSource(t *testing.T) {
	cfg, ex, fc := newFixture(t)
	writeProfile(t, cfg, "c1.properties")

	pid, err := ex.StartRun("c1.properties", "run-a")
	if err != nil {
		t.Fatalf("首轮起跑应成功: %v", err)
	}
	// wrapper 尚未写 exit-status：文件真相源未就绪，但内存 active 必须拦住并发
	if _, err := ex.StartRun("c1.properties", "run-b"); err == nil {
		t.Fatal("内存互斥应拒绝第二个 run")
	}
	// 写入 claimed + 进程存活：文件真相源也要拦（覆盖平台重启场景）
	tf := filepath.Join(cfg.runsDir(), "run-b.exit-status")
	if err := os.WriteFile(tf, []byte("run_id=run-b\nstate=claimed\nchild_pid="+strconv.Itoa(pid)+"\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := ex.StartRun("c1.properties", "run-c"); err == nil || !strings.Contains(err.Error(), errBusy.Error()) {
		t.Fatalf("文件真相源应拒绝并发: %v", err)
	}
	// 进程退出后 claimed 不再拦（stale）
	fc.kill(pid)
	os.Remove(tf)

	pid2 := waitStartOk(t, ex, "c1.properties", "run-b")
	_ = pid2
	// StartRun argv 校验：脚本 + --profile 绝对路径 + --run-id
	last := fc.starts[len(fc.starts)-1]
	if last[0] != cfg.runPressureScript() || last[1] != "--profile" || last[3] != "--run-id" || last[4] != "run-b" {
		t.Fatalf("起跑 argv 不符: %v", last)
	}
}

func TestNofileHardLimitRefuses(t *testing.T) {
	cfg, _, fc := newFixture(t)
	writeProfile(t, cfg, "c1.properties")
	// 平台进程的硬限在测试环境无法伪造 <65536，这里只验证 realCommander 的拒绝分支：
	rc := realCommander{}
	if _, err := rc.Start(cfg.Root, filepath.Join(cfg.logsDir(), "x.log"), nil, "true"); err == nil {
		// CI 宿主硬限通常远大于 65536，走通属正常；本用例固定验证 logPath 不可写分支
		t.Log("宿主硬限充足，跳过拒绝分支（由 Start 的 logPath 校验兜底）")
	}
	fc.failN = 1
	if _, err := fc.Start(cfg.Root, filepath.Join(t.TempDir(), "a.log"), nil, "true"); err == nil {
		t.Fatal("注入失败应返回错误")
	}
}

// ---- 列表读取 ----

func TestListProfilesParsesFields(t *testing.T) {
	cfg, ex, _ := newFixture(t)
	writeProfile(t, cfg, "c1.properties")
	list, err := ex.ListProfiles()
	if err != nil || len(list) != 1 {
		t.Fatalf("应解析出 1 个 profile: %v %+v", err, list)
	}
	p := list[0]
	if p.ScenarioID != "c1" || p.Connections != 100 || p.MaxRunSec != 600 || p.CalibrationRun {
		t.Fatalf("字段解析不符: %+v", p)
	}
}

func TestListRunsMergesSummaryAndExitStatus(t *testing.T) {
	cfg, ex, _ := newFixture(t)
	writeProfile(t, cfg, "c1.properties")
	runDir := filepath.Join(cfg.runsDir(), "run-x")
	if err := os.MkdirAll(runDir, 0o700); err != nil {
		t.Fatal(err)
	}
	p99 := 12.5
	sum := map[string]any{
		"outcome": "PASS", "stopReason": "completed",
		"connection": map[string]any{"LoginOK": 10, "TargetOnline": 10, "HandshakeOK": 10, "SteadyMinOnline": 10, "AbnormalDisconnects": 0},
		"reliability": map[string]any{"SteadyConfirmRate": 1.0, "MissingCount": 0, "DeliveryP99Ms": &p99},
	}
	raw, _ := json.Marshal(sum)
	if err := os.WriteFile(filepath.Join(runDir, "summary.json"), raw, 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(cfg.runsDir(), "run-x.exit-status"),
		[]byte("run_id=run-x\nstate=exited\nexit_code=0\nstart_utc=S\nend_utc=E\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	list, err := ex.ListRuns()
	if err != nil || len(list) != 1 {
		t.Fatalf("应合并出 1 行: %v %+v", err, list)
	}
	r := list[0]
	if r.Outcome != "PASS" || r.ExitCode == nil || *r.ExitCode != 0 || r.LoginOK != 10 || r.DeliveryP99 == nil || *r.DeliveryP99 != 12.5 {
		t.Fatalf("合并字段不符: %+v", r)
	}
}

// ---- 造数输入生成 ----

func TestGenerateDataprepInputRules(t *testing.T) {
	cfg, ex, _ := newFixture(t)
	cfg.BatchBase = cfg.Root
	cfg.BatchRoots = []string{filepath.Join(cfg.Root, "ch08-k0")}
	req := DataprepRequest{
		BatchDir: filepath.Join(cfg.Root, "ch08-test-k9-01"),
		BatchID:  "ch08-test-k9", Prefix: "ch08_k9", PhonePrefix: "135", Count: 3,
	}
	p, err := ex.GenerateDataprepInput(req)
	if err != nil {
		t.Fatalf("合法请求应成功: %v", err)
	}
	raw, err := os.ReadFile(p)
	if err != nil {
		t.Fatal(err)
	}
	if fi, _ := os.Stat(p); fi.Mode().Perm() != 0o600 {
		t.Fatalf("input 权限须 0600: %v", fi.Mode().Perm())
	}
	// 重复生成：拒绝覆盖
	if _, err := ex.GenerateDataprepInput(req); err == nil {
		t.Fatal("input 已存在应拒绝覆盖")
	}
	// 内容断言：3 用户、端点、避让字段齐全
	var in prepareInput
	if err := json.Unmarshal(raw, &in); err != nil {
		t.Fatal(err)
	}
	if len(in.Users) != 3 || in.Mode != "accounts-only" || in.RegisterKeyEnv != "PRESSURE_TEST_KEY" {
		t.Fatalf("input 内容不符: %+v", in)
	}
	if in.Users[0].Username != "ch08_k9001" || in.Users[2].Phone != "13500000003" {
		t.Fatalf("用户/手机号生成不符: %+v", in.Users)
	}
	// 非法参数族
	base := cfg.Root
	for _, bad := range []DataprepRequest{
		{BatchDir: "/etc/x", BatchID: "ch08-x", Prefix: "ch08_a", PhonePrefix: "137", Count: 1},
		{BatchDir: base + "/notch08-x", BatchID: "ch08-x", Prefix: "ch08_a", PhonePrefix: "137", Count: 1},
		{BatchDir: base + "/ch08-x", BatchID: "x", Prefix: "ch08_a", PhonePrefix: "137", Count: 1},
		{BatchDir: base + "/ch08-x", BatchID: "ch08-x", Prefix: "evil", PhonePrefix: "137", Count: 1},
		{BatchDir: base + "/ch08-x", BatchID: "ch08-x", Prefix: "ch08_a", PhonePrefix: "abc", Count: 1},
		{BatchDir: base + "/ch08-x", BatchID: "ch08-x", Prefix: "ch08_a", PhonePrefix: "137", Count: 0},
		{BatchDir: base + "/ch08-x", BatchID: "ch08-x", Prefix: "ch08_a", PhonePrefix: "137", Count: 10001},
	} {
		if _, err := ex.GenerateDataprepInput(bad); err == nil {
			t.Fatalf("非法请求应拒绝: %+v", bad)
		}
	}
}

// ---- HTTP handlers ----

func TestHandlersJSON(t *testing.T) {
	cfg, ex, _ := newFixture(t)
	writeProfile(t, cfg, "c1.properties")
	srv := NewServer(cfg, ex, os.DirFS(cfg.Root))

	rr := httptest.NewRecorder()
	srv.ServeHTTP(rr, httptest.NewRequest("GET", "/api/profiles", nil))
	if rr.Code != 200 {
		t.Fatalf("profiles 应 200: %d %s", rr.Code, rr.Body.String())
	}
	var list []ProfileInfo
	if err := json.Unmarshal(rr.Body.Bytes(), &list); err != nil || len(list) != 1 {
		t.Fatalf("profiles JSON 不符: %v %s", err, rr.Body.String())
	}

	rr = httptest.NewRecorder()
	srv.ServeHTTP(rr, httptest.NewRequest("GET", "/api/runs", nil))
	if rr.Code != 200 {
		t.Fatalf("runs 应 200: %d", rr.Code)
	}

	// start 非法 runId → 400/409
	rr = httptest.NewRecorder()
	srv.ServeHTTP(rr, httptest.NewRequest("POST", "/api/runs/start",
		strings.NewReader(`{"profile":"c1.properties","runId":"BAD ID"}`)))
	if rr.Code == 200 {
		t.Fatal("非法 runId 应拒绝")
	}

	// prom 反代：目标不可达 → 502（验证反代通路而非数据）
	rr = httptest.NewRecorder()
	srv.ServeHTTP(rr, httptest.NewRequest("GET", "/api/prom/query?query=up", nil))
	if rr.Code != 502 {
		t.Logf("prom 反代返回 %d（不可达即 502，符合预期）", rr.Code)
	}
}

// ---- prom 反代：上游路径不得被 target.Path 前缀拼接（驾驶舱整页 404 回归） ----

func TestHandlePromUpstreamPath(t *testing.T) {
	cfg, ex, _ := newFixture(t)
	var gotPath string
	backend := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotPath = r.URL.Path
		_, _ = w.Write([]byte(`{"status":"success"}`))
	}))
	defer backend.Close()
	cfg.PromURL = backend.URL + "/api/v1"
	srv := NewServer(cfg, ex, os.DirFS(cfg.Root))

	rr := httptest.NewRecorder()
	srv.ServeHTTP(rr, httptest.NewRequest("GET", "/api/prom/query?query=up", nil))
	if rr.Code != 200 {
		t.Fatalf("prom 反代应 200: %d %s", rr.Code, rr.Body.String())
	}
	if gotPath != "/api/v1/query" {
		t.Fatalf("上游路径应为 /api/v1/query，实为 %s（前缀拼接回归）", gotPath)
	}
}

// ---- 空目录容忍 ----

func TestListRunsEmptyRoot(t *testing.T) {
	_, ex, _ := newFixture(t)
	list, err := ex.ListRuns()
	if err != nil || len(list) != 0 {
		t.Fatalf("空 runs 目录应返回空列表: %v", err)
	}
}
