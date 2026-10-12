package dataprep

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"

	"im-stress-test/internal"
)

var testHosts = []string{"127.0.0.1"} // httptest 为 127.0.0.1；生产 main 固定白名单

var redirectTargetHits atomic.Int64

func testKey(t *testing.T) string {
	t.Setenv("DATAPREP_TEST_KEY", "e2e-register-key")
	return "e2e-register-key"
}

func quietLog(string, ...any) {}

// writeInput 构造输入；双源默认同 origin（单服务测试），双源测试另行赋值。
func writeInput(t *testing.T, dir string, endpoint string, mutate func(*Input)) *Input {
	t.Helper()
	in := &Input{
		BatchID:          "ch08-test-batch",
		Endpoint:         endpoint,
		RegisterEndpoint: endpoint,
		RegisterKeyEnv:   "DATAPREP_TEST_KEY",
		GroupName:        "ch08-pressure-group",
	}
	for i := 1; i <= 10; i++ {
		in.Users = append(in.Users, InputUser{
			Username: fmt.Sprintf("ch08_s%03d", i),
			Password: fmt.Sprintf("Passw0rd%d", i),
			Phone:    fmt.Sprintf("1380000%04d", i),
		})
	}
	outDir := filepath.Join(t.TempDir(), "out")
	if err := os.MkdirAll(outDir, 0o700); err != nil {
		t.Fatal(err)
	}
	in.StateFile = filepath.Join(outDir, "state.json")
	in.AccountsOut = filepath.Join(outDir, "accounts.csv")
	in.MembersOut = filepath.Join(outDir, "members.json")
	in.SummaryOut = filepath.Join(outDir, "summary.json")
	if mutate != nil {
		mutate(in)
	}
	return in
}

// ---- 全链路与幂等 ----

// 全链路成功 + 双源契约：注册只打注册源（不带 /im-auth 前缀）、密钥只发注册源、
// 网关收到 0 次注册路径、业务请求带 Bearer；好友 requestId 经申请列表核实（data=null）。
func TestRunHappyPathDualOrigin(t *testing.T) {
	key := testKey(t)
	gw, auth, f := startDualFake(t)
	in := writeInput(t, t.TempDir(), gw, nil)
	in.RegisterEndpoint = auth

	state, err := Run(in, testHosts, quietLog)
	if err != nil {
		t.Fatalf("准备失败: %v", err)
	}
	if f.wrongPathHits != 0 {
		t.Fatalf("注册不得误打网关（前缀路径命中 %d）", f.wrongPathHits)
	}
	if f.authSrvForeignHits != 0 {
		t.Fatalf("注册源不得收到非注册请求（%d）", f.authSrvForeignHits)
	}
	if len(f.keyHeaderOn["business"]) != 0 {
		t.Fatalf("业务请求不得携带注册密钥: %v", f.keyHeaderOn["business"])
	}
	if len(f.keyHeaderOn["register"]) != 10 || f.keyHeaderOn["register"][0] != key {
		t.Fatalf("注册应带密钥 10 次: %v", f.keyHeaderOn["register"])
	}
	if f.reg() != 10 {
		t.Fatalf("注册应恰好 10 次，得到 %d", f.reg())
	}
	// 好友：send data=null 契约下，handle 的 requestId 必须来自申请列表且唯一命中
	if state.FriendPair.UserA != "ch08_s001" || state.FriendPair.UserB != "ch08_s002" || !state.FriendPair.Done {
		t.Fatalf("好友对应为首两人且完成: %+v", state.FriendPair)
	}
	if got := len(f.friendsOf[f.uids["ch08_s001"]]); got != 1 {
		t.Fatalf("users[0] 应恰好 1 个好友，得到 %d", got)
	}
	// 群 10 人（自动含群主）、UID 唯一
	g := f.groups[state.Group.GroupID]
	if len(g.Members) != 10 || g.Owner != f.uids["ch08_s001"] {
		t.Fatalf("群应 10 人且群主为 users[0]: %+v", g)
	}
	seen := map[string]bool{}
	for _, u := range state.Users {
		if u.UID == "" || seen[u.UID] {
			t.Fatalf("UID 必须非空且互异: %+v", u)
		}
		seen[u.UID] = true
	}
	// 业务请求带 Bearer
	if f.authOn["/im-business/api/group/create"] != 1 {
		t.Fatalf("业务请求必须带 Bearer: %v", f.authOn)
	}
}

// 幂等续跑：完成态重复运行成功，不新增账号/好友/群；输出字节不变（稳定 GeneratedAt）。
func TestRunIdempotentRerun(t *testing.T) {
	testKey(t)
	endpoint, f := startFake(t)
	in := writeInput(t, t.TempDir(), endpoint, nil)
	if _, err := Run(in, testHosts, quietLog); err != nil {
		t.Fatal(err)
	}
	regFirst, createFirst, loginFirst := f.reg(), f.creates(), f.logins()
	acc1, _ := os.ReadFile(in.AccountsOut)
	mem1, _ := os.ReadFile(in.MembersOut)
	sum1, _ := os.ReadFile(in.SummaryOut)

	if _, err := Run(in, testHosts, quietLog); err != nil {
		t.Fatalf("完成态续跑应成功: %v", err)
	}
	if f.reg() != regFirst {
		t.Fatalf("续跑不得重复注册: %d → %d", regFirst, f.reg())
	}
	if f.creates() != createFirst {
		t.Fatalf("续跑不得重复建群: %d → %d", createFirst, f.creates())
	}
	if f.logins() <= loginFirst {
		t.Fatal("续跑必须对全部用户真实登录复核 UID")
	}
	acc2, _ := os.ReadFile(in.AccountsOut)
	mem2, _ := os.ReadFile(in.MembersOut)
	sum2, _ := os.ReadFile(in.SummaryOut)
	if string(acc1) != string(acc2) || string(mem1) != string(mem2) || string(sum1) != string(sum2) {
		t.Fatal("续跑输出必须字节一致（稳定生成时间）")
	}
}

// ---- 失败与停止 ----

// 注册业务失败：立即停止，不继续好友/建群。
func TestRunStopsOnRegisterBusinessFailure(t *testing.T) {
	testKey(t)
	endpoint, f := startFake(t)
	in := writeInput(t, t.TempDir(), endpoint, func(in *Input) {
		f.registerCode = -200
		f.registerMsg = "手机号格式不正确"
	})
	_, err := Run(in, testHosts, quietLog)
	var so *StopOutcome
	if !errors.As(err, &so) || !strings.HasPrefix(so.Step, "register:") {
		t.Fatalf("应停止于注册步骤: %v", err)
	}
	if f.creates() != 0 || len(f.requests) != 0 {
		t.Fatal("注册失败后不得继续好友/建群")
	}
}

// 注册响应丢失（已落库）续接：登录核实采纳，注册只调一次。
func TestRunResumeAfterRegisterResponseLost(t *testing.T) {
	testKey(t)
	endpoint, f := startFake(t)
	in := writeInput(t, t.TempDir(), endpoint, func(in *Input) {
		f.dropUser = "ch08_s003"
	})
	state, err := Run(in, testHosts, quietLog)
	if err != nil {
		t.Fatalf("login-probe 应完成续接: %v", err)
	}
	if f.reg() != 10 {
		t.Fatalf("注册应恰好 10 次（响应丢失不重复注册），得到 %d", f.reg())
	}
	u3 := state.Users[2]
	if !u3.Registered || !u3.UIDVerified || u3.UID != f.uids["ch08_s003"] {
		t.Fatalf("第 3 用户应经登录核实续接: %+v", u3)
	}
}

// 注册响应丢失 + 登录网络失败：不得当作"明确不存在"再注册 → 停止（注册只 1 次）。
func TestRunStopsWhenLoginProbeTransportFails(t *testing.T) {
	testKey(t)
	endpoint, f := startFake(t)
	in := writeInput(t, t.TempDir(), endpoint, func(in *Input) {
		f.dropNoStore = "ch08_s004" // 注册断连且未落库
		f.setLoginTransport("ch08_s004")
	})
	_, err := Run(in, testHosts, quietLog)
	var so *StopOutcome
	if !errors.As(err, &so) || !strings.Contains(so.Reason, "停止而非重复注册") {
		t.Fatalf("登录网络失败应停止而非重试注册: %v", err)
	}
	// 注册命中 = 前 3 个用户 + ch08_s004 的首次（不得重试）
	if f.reg() != 4 {
		t.Fatalf("不得重试注册，注册调用应 4 次（3 正常+1 丢失），得到 %d", f.reg())
	}
}

// "用户已存在" + 本批密码不可登录 = 未知账号 → 停止，不覆盖不复用。
func TestRunStopsOnUnknownExistingAccount(t *testing.T) {
	testKey(t)
	endpoint, f := startFake(t)
	in := writeInput(t, t.TempDir(), endpoint, func(in *Input) {
		f.registered["ch08_s002"] = "OtherPass99"
		f.uids["ch08_s002"] = "999999"
	})
	_, err := Run(in, testHosts, quietLog)
	var so *StopOutcome
	if !errors.As(err, &so) || !strings.Contains(so.Reason, "已存在") {
		t.Fatalf("未知既有账号应停止: %v", err)
	}
	if f.registered["ch08_s002"] != "OtherPass99" {
		t.Fatal("不得覆盖既有账号密码")
	}
}

// 群创建响应丢失：服务端已建群 → 按成员集合+群名+owner 唯一匹配续接，只建一次。
func TestRunResumeAfterGroupCreateResponseLost(t *testing.T) {
	testKey(t)
	endpoint, f := startFake(t)
	in := writeInput(t, t.TempDir(), endpoint, func(in *Input) {
		f.dropGroup = true
	})
	state, err := Run(in, testHosts, quietLog)
	if err != nil {
		t.Fatalf("建群响应丢失应经匹配续接: %v", err)
	}
	if f.creates() != 1 {
		t.Fatalf("建群应恰好 1 次，得到 %d", f.creates())
	}
	if state.Group.GroupID != f.droppedGrp || !state.Group.Verified {
		t.Fatalf("应采纳已落库群并核验: %+v", state.Group)
	}
}

// 建群 attempted 已持久化但进程在核实前退出（清单 GroupID 空）→ 下次运行采纳，不重复建群。
func TestRunAdoptGroupFromPersistedAttemptMarker(t *testing.T) {
	testKey(t)
	endpoint, f := startFake(t)
	in := writeInput(t, t.TempDir(), endpoint, nil)
	if _, err := Run(in, testHosts, quietLog); err != nil {
		t.Fatal(err)
	}
	original := f.groups // 保留既有群
	// 模拟"建群已生效但清单只写了 attempted"：清空 GroupID/Verified，保留 Attempted
	st, err := LoadState(in.StateFile, in)
	if err != nil {
		t.Fatal(err)
	}
	gid := st.Group.GroupID
	st.Group.GroupID = ""
	st.Group.Verified = false
	st.Group.Attempted = true
	if err := st.Save(in.StateFile); err != nil {
		t.Fatal(err)
	}
	_ = original
	state, err := Run(in, testHosts, quietLog)
	if err != nil {
		t.Fatalf("attempted 标记应驱动恢复采纳: %v", err)
	}
	if state.Group.GroupID != gid {
		t.Fatalf("应采纳原群 %s，得到 %s", gid, state.Group.GroupID)
	}
	if f.creates() != 1 {
		t.Fatalf("恢复不得重复建群，建群次数 %d", f.creates())
	}
}

// 成员集合错误：核验失败报告差异，不重建群。
func TestRunFailsOnWrongGroupMembers(t *testing.T) {
	testKey(t)
	endpoint, f := startFake(t)
	in := writeInput(t, t.TempDir(), endpoint, func(in *Input) {
		f.wrongMembers = true
	})
	_, err := Run(in, testHosts, quietLog)
	var so *StopOutcome
	if !errors.As(err, &so) || so.Step != "group-verify" || !strings.Contains(so.Reason, "999999") {
		t.Fatalf("错误成员集合应报告差异: %v", err)
	}
	if f.creates() != 1 {
		t.Fatalf("核验失败不得重建群，建群次数 %d", f.creates())
	}
}

// 重定向不泄密：注册 302 → 拒绝跟随，受控重定向目标零请求。
func TestRegisterRefusesRedirect(t *testing.T) {
	testKey(t)
	evil := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		redirectTargetHits.Add(1)
	}))
	t.Cleanup(evil.Close)
	endpoint, f := startFake(t)
	f.redirectReg = true
	f.redirectTo = evil.URL
	in := writeInput(t, t.TempDir(), endpoint, nil)
	if _, err := Run(in, testHosts, quietLog); err == nil {
		t.Fatal("重定向注册应失败")
	}
	if redirectTargetHits.Load() != 0 {
		t.Fatal("重定向目标不得收到请求（密钥未外泄）")
	}
}

// ---- 清单落盘失败必须阻止 HTTP 写 ----

func TestRunAbortsBeforeHTTPWhenStateSaveFails(t *testing.T) {
	testKey(t)
	endpoint, f := startFake(t)
	in := writeInput(t, t.TempDir(), endpoint, nil)
	// 状态目录只读 → 首次 attempted 落盘失败 → 必须在任何注册 HTTP 前停止
	outDir := filepath.Dir(in.StateFile)
	if err := os.Chmod(outDir, 0o555); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chmod(outDir, 0o700) })
	_, err := Run(in, testHosts, quietLog)
	var so *StopOutcome
	if !errors.As(err, &so) || !strings.Contains(so.Reason, "清单落盘失败") {
		t.Fatalf("落盘失败应停止: %v", err)
	}
	if f.reg() != 0 {
		t.Fatalf("落盘失败后不得发 HTTP 写请求，注册命中 %d", f.reg())
	}
}

// ---- 输入绑定（零 HTTP 拒绝） ----

func TestRefuseResumeOnInputMismatch(t *testing.T) {
	testKey(t)
	endpoint, f := startFake(t)
	in := writeInput(t, t.TempDir(), endpoint, nil)
	if _, err := Run(in, testHosts, quietLog); err != nil {
		t.Fatal(err)
	}
	base := f.reg()
	// 群名变化
	inMutated := writeInput(t, t.TempDir(), endpoint, nil)
	inMutated.StateFile = in.StateFile
	inMutated.GroupName = "another-group"
	_, err := Run(inMutated, testHosts, quietLog)
	var pe *PolicyError
	if !errors.As(err, &pe) || !strings.Contains(err.Error(), "groupName") {
		t.Fatalf("群名变化应零 HTTP 拒绝: %v", err)
	}
	// 用户数变少
	inShort := writeInput(t, t.TempDir(), endpoint, nil)
	inShort.StateFile = in.StateFile
	inShort.Users = inShort.Users[:3]
	_, err = Run(inShort, testHosts, quietLog)
	if !errors.As(err, &pe) {
		t.Fatalf("用户数变化应零 HTTP 拒绝: %v", err)
	}
	// 端点变化
	inOther := writeInput(t, t.TempDir(), "http://192.168.1.131:8090", nil)
	inOther.StateFile = in.StateFile
	inOther.RegisterEndpoint = inOther.Endpoint
	_, err = Run(inOther, []string{"192.168.1.131"}, quietLog)
	if !errors.As(err, &pe) || !strings.Contains(err.Error(), "endpoint") {
		t.Fatalf("端点变化应零 HTTP 拒绝: %v", err)
	}
	if f.reg() != base {
		t.Fatalf("绑定拒绝必须零 HTTP，注册命中 %d → %d", base, f.reg())
	}
}

// 路径互异：state 路径等于输入路径 → 本地拒绝（防覆盖凭据）。
func TestRefuseStatePathCollidingWithInput(t *testing.T) {
	testKey(t)
	endpoint, _ := startFake(t)
	in := writeInput(t, t.TempDir(), endpoint, nil)
	// 同一物理文件同时充当输入与 state
	inputPath := filepath.Join(t.TempDir(), "prepare.json")
	in.StateFile = inputPath
	data, _ := json.Marshal(in)
	if err := os.WriteFile(inputPath, data, 0o600); err != nil {
		t.Fatal(err)
	}
	_, err := LoadInput(inputPath)
	var pe *PolicyError
	if !errors.As(err, &pe) || !strings.Contains(err.Error(), "互异") {
		t.Fatalf("state=输入路径应被路径互异校验拒绝: %v", err)
	}
}

// ---- 输入权限/白名单/密钥 ----

func TestInputPermissionEnforced(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "prepare.json")
	content := fmt.Sprintf(`{"batchId":"b","endpoint":"http://192.168.1.101:8090","registerEndpoint":"http://192.168.1.101:8090","registerKeyEnv":"K","groupName":"g","users":[{"username":"ch08_s001","password":"Passw0rd1","phone":"13800000001"}],"stateFile":"/tmp/x/state.json","accountsOut":"/tmp/x/a.csv","membersOut":"/tmp/x/m.json","summaryOut":"/tmp/x/s.json"}`)
	if err := os.WriteFile(p, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	_, err := LoadInput(p)
	var pe *PolicyError
	if !errors.As(err, &pe) || !strings.Contains(err.Error(), "0600") {
		t.Fatalf("0644 输入应以策略拒绝: %v", err)
	}
}

func TestEndpointWhitelist(t *testing.T) {
	prod := ProductionHosts
	if err := ValidateEndpoint("http://192.168.1.101:8090", prod); err != nil {
		t.Fatalf("白名单主机应通过: %v", err)
	}
	for _, bad := range []string{
		"http://10.0.0.1:8090", "http://192.168.1.101 evil", "http://192.168.1.101:8090.evil.com",
		"ftp://192.168.1.101", "http://user@192.168.1.101:8090",
	} {
		if err := ValidateEndpoint(bad, prod); err == nil {
			t.Fatalf("未知目标应拒绝: %q", bad)
		}
	}
	if err := ValidateEndpoint("http://192.168.1.1011:8090", prod); err == nil {
		t.Fatal("host 192.168.1.1011 不得因前缀匹配放行")
	}
}

func TestMissingKeyEnvRefused(t *testing.T) {
	t.Setenv("DATAPREP_TEST_KEY", "")
	endpoint, _ := startFake(t)
	in := writeInput(t, t.TempDir(), endpoint, nil)
	_, err := Run(in, testHosts, quietLog)
	var pe *PolicyError
	if !errors.As(err, &pe) || !strings.Contains(err.Error(), "环境变量") {
		t.Fatalf("密钥缺失应策略拒绝: %v", err)
	}
}

// ---- 输出 → 真实 LoadProfile/Preflight 交叉验证 ----

func TestOutputsConsumableByStressTestLoader(t *testing.T) {
	testKey(t)
	endpoint, _ := startFake(t)
	in := writeInput(t, t.TempDir(), endpoint, nil)
	state, err := Run(in, testHosts, quietLog)
	if err != nil {
		t.Fatal(err)
	}
	// 用真实压测器加载器消费输出：g1 profile（成员清单=数字 JSON；账号 CSV）
	groupID := state.Group.GroupID
	profile := fmt.Sprintf(`
specVersion=1
scenarioId=g1
clientModel=delivery-only
target=192.168.1.101:8090
authBase=http://192.168.1.101:8090
accountsFile=%s
connections=10
rampUpPerSec=10
messageSizeBytes=256
messageRatePerSec=5
warmupSec=0
steadySec=5
drainSec=1
cleanupTimeoutSec=1
groupMembersFile=%s
groupSenders=2
groupId=%s
maxReplayEvents=100000
maxPlanEntries=100000
calibrationRun=true
`, in.AccountsOut, in.MembersOut, groupID)
	profPath := filepath.Join(t.TempDir(), "g1.properties")
	if err := os.WriteFile(profPath, []byte(profile), 0o600); err != nil {
		t.Fatal(err)
	}
	prof, err := internal.LoadProfile(profPath)
	if err != nil {
		t.Fatalf("真实 LoadProfile 必须能消费准备输出: %v", err)
	}
	if len(prof.GroupMembers()) != 10 {
		t.Fatalf("成员清单应被解析为 10 个 uint64，得到 %d", len(prof.GroupMembers()))
	}
	pf := internal.Preflight(prof)
	if pf.Err != nil {
		t.Fatalf("真实 Preflight 必须通过准备输出校验: %v", pf.Err)
	}
}

// ---- 预检 ----

func TestPreflightLocalOnly(t *testing.T) {
	testKey(t)
	endpoint, f := startFake(t)
	in := writeInput(t, t.TempDir(), endpoint, nil)
	if _, err := LoadInput(writeInputFile(t, in)); err != nil {
		t.Fatalf("合法输入应通过: %v", err)
	}
	if err := ValidateEndpoint(in.Endpoint, testHosts); err != nil {
		t.Fatalf("端点应通过: %v", err)
	}
	if err := ValidateEndpoint(in.RegisterEndpoint, testHosts); err != nil {
		t.Fatalf("注册源应通过: %v", err)
	}
	if f.reg() != 0 || f.logins() != 0 || f.creates() != 0 {
		t.Fatalf("预检零网络断言失败: reg=%d login=%d group=%d", f.reg(), f.logins(), f.creates())
	}
}

func writeInputFile(t *testing.T, in *Input) string {
	t.Helper()
	data, _ := json.Marshal(in)
	p := filepath.Join(t.TempDir(), "prepare.json")
	if err := os.WriteFile(p, data, 0o600); err != nil {
		t.Fatal(err)
	}
	return p
}

// ---- B 批第 0 项：注册续接反例（attempted 来源必须真实） ----

// 反例 1：全新清单 + 服务端预置同名同密码账号 + 首次 Register 明确"已存在"——
// 必须停止并持久化冲突，不得经登录采纳为本批创建，不得继续好友/群；
// 下次运行按冲突立即停止（零新增 HTTP）。
func TestRunFreshRegisterConflictStops(t *testing.T) {
	testKey(t)
	endpoint, f := startFake(t)
	in := writeInput(t, t.TempDir(), endpoint, nil)
	// 预置同名同密码（与本批输入完全一致的凭据）
	f.registered["ch08_s002"] = "Passw0rd2"
	f.uids["ch08_s002"] = "888888"
	_, err := Run(in, testHosts, quietLog)
	var so *StopOutcome
	if !errors.As(err, &so) || !strings.Contains(so.Step, "register:ch08_s002") {
		t.Fatalf("首次注册明确冲突应停止: %v", err)
	}
	// 冲突持久化：下次运行不再当"未决"采纳
	st, err := LoadState(in.StateFile, in)
	if err != nil {
		t.Fatal(err)
	}
	if !st.Users[1].Conflicted {
		t.Fatal("明确业务冲突必须持久化（Conflicted）")
	}
	// 冲突响应不得驱动登录采纳
	if st.Users[1].Registered {
		t.Fatal("首次明确冲突不得经登录采纳为本批创建")
	}
	// 不继续好友/群
	if f.creates() != 0 || len(f.requests) != 0 {
		t.Fatal("冲突停止后不得继续好友/建群")
	}
	// 下次运行：按冲突立即停止，除已完成用户的例行登录外零新增写请求
	regBefore, createBefore := f.reg(), f.creates()
	_, err = Run(in, testHosts, quietLog)
	if !errors.As(err, &so) || !strings.Contains(so.Reason, "冲突") {
		t.Fatalf("下次运行应按持久化冲突停止: %v", err)
	}
	if f.reg() != regBefore || f.creates() != createBefore {
		t.Fatalf("冲突后续跑零新增写请求: reg %d→%d create %d→%d",
			regBefore, f.reg(), createBefore, f.creates())
	}
}

// 反例 2：磁盘已有 Attempted=true、Registered=false（上轮请求未决），服务端账号已存在——
// 恢复必须先 Login 核验再更新清单；该用户新增 Register 调用数=0，不得再次注册后用冲突响应驱动恢复。
func TestRunUndeterminedAttemptedResumeZeroRegister(t *testing.T) {
	testKey(t)
	endpoint, f := startFake(t)
	in := writeInput(t, t.TempDir(), endpoint, func(in *Input) {
		f.dropUser = "ch08_s003"         // run1：已落库但响应丢失
		f.setLoginTransport("ch08_s003") // run1：登录核实网络失败 → 保持未决停止
	})
	_, err := Run(in, testHosts, quietLog)
	var so *StopOutcome
	if !errors.As(err, &so) {
		t.Fatalf("run1 应因登录核实失败停止: %v", err)
	}
	// 清单：s003 未决（attempted 且未注册）
	st, err := LoadState(in.StateFile, in)
	if err != nil {
		t.Fatal(err)
	}
	if !st.Users[2].Attempted || st.Users[2].Registered {
		t.Fatalf("前置：s003 应为未决 attempted: %+v", st.Users[2])
	}
	// run2：网络恢复 → 未决用户只经登录核验恢复，Register 调用数 0
	f.setLoginTransport("")
	regBefore := f.regOf("ch08_s003")
	state, err := Run(in, testHosts, quietLog)
	if err != nil {
		t.Fatalf("run2 应完成恢复: %v", err)
	}
	// 该未决用户新增 Register 调用数必须为 0（后续新用户首次注册不受限）
	if f.regOf("ch08_s003") != regBefore {
		t.Fatalf("未决恢复不得再次注册：s003 注册命中 %d → %d", regBefore, f.regOf("ch08_s003"))
	}
	if !state.Users[2].Registered || state.Users[2].UID != f.uids["ch08_s003"] {
		t.Fatalf("s003 应经登录核验恢复 UID: %+v", state.Users[2])
	}
	if !state.Group.Verified {
		t.Fatal("恢复后应完成全流程")
	}
}
