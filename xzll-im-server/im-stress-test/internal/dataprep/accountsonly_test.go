package dataprep

// C1-100-A：accounts-only 仅账号准备模式（pressure-test-data-api-v1 §4）。
//   - 显式 mode="accounts-only"：上限 100，跳过全部好友/群 HTTP、不写 members 输出；
//   - 缺省 mode：原 10 人好友/群模式，行为与 fingerprint 与既有批次兼容；
//   - 模式绑定 state/指纹：切换/未知 mode 零 HTTP 拒绝；续接与幂等语义不变。

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// accountsOnlyInput 构造 mode=accounts-only 输入：n 个 ch08_c1aNNN 用户，
// 省略 groupName/membersOut。
func accountsOnlyInput(t *testing.T, dir string, endpoint string, n int, mutate func(*Input)) *Input {
	t.Helper()
	in := writeInput(t, dir, endpoint, func(in *Input) {
		in.Mode = ModeAccountsOnly
		in.GroupName = ""
		in.MembersOut = ""
		in.Users = nil
		for i := 1; i <= n; i++ {
			in.Users = append(in.Users, InputUser{
				Username: fmt.Sprintf("ch08_c1a%03d", i),
				Password: fmt.Sprintf("Passw0rd%03d", i),
				Phone:    fmt.Sprintf("139%08d", i),
			})
		}
		if mutate != nil {
			mutate(in)
		}
	})
	return in
}

func csvLines(t *testing.T, path string) int {
	t.Helper()
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("账号 CSV 不可读: %v", err)
	}
	return strings.Count(strings.TrimRight(string(data), "\n"), "\n") + 1
}

// 100 账号全链路：恰 100 注册 POST + 100 真实登录核对，UID 互异；
// 好友/群接口 0 命中；无 members 产物；CSV 100 行；state 无好友/群痕迹。
func TestAccountsOnlyHundredUsersHappyPath(t *testing.T) {
	testKey(t)
	srv, f := startFake(t)
	in := accountsOnlyInput(t, t.TempDir(), srv, 100, nil)

	state, err := Run(in, testHosts, quietLog)
	if err != nil {
		t.Fatalf("accounts-only 准备失败: %v", err)
	}
	if got := f.reg(); got != 100 {
		t.Fatalf("注册应恰 100 次，得到 %d", got)
	}
	if got := f.logins(); got != 100 {
		t.Fatalf("每用户每轮必须真实登录核对（100），得到 %d", got)
	}
	if len(f.requests) != 0 || f.creates() != 0 || len(f.groups) != 0 {
		t.Fatalf("accounts-only 不得产生好友/群请求: requests=%d creates=%d groups=%d", len(f.requests), f.creates(), len(f.groups))
	}
	seen := map[string]bool{}
	for i := range state.Users {
		u := state.Users[i]
		if !u.Registered || !u.UIDVerified || u.UID == "" || seen[u.UID] {
			t.Fatalf("100 UID 必须全部真实核验且互异: [%d]=%+v", i, u)
		}
		seen[u.UID] = true
	}
	if len(seen) != 100 {
		t.Fatalf("UID 去重后应 100，得到 %d", len(seen))
	}
	if state.Group.GroupID != "" || state.Group.Attempted || state.Group.Name != "" || state.FriendPair.Attempted || state.FriendPair.Done {
		t.Fatalf("accounts-only 不得有好友/群状态: %+v %+v", state.FriendPair, state.Group)
	}
	if got := csvLines(t, in.AccountsOut); got != 101 {
		t.Fatalf("账号 CSV 应 100 行+表头，得到 %d", got)
	}
	if _, err := os.Stat(in.MembersOut); !os.IsNotExist(err) {
		t.Fatalf("accounts-only 不得写 members 输出: %v", err)
	}
	if _, err := os.Stat(in.SummaryOut); err != nil {
		t.Fatalf("摘要应写出: %v", err)
	}
}

// 上限 101 拒绝（本地校验，零网络）。
func TestAccountsOnlyRejects10001Users(t *testing.T) {
	in := &Input{Mode: ModeAccountsOnly, BatchID: "b", Endpoint: "http://127.0.0.1:1", RegisterEndpoint: "http://127.0.0.1:1", RegisterKeyEnv: "K"}
	for i := 1; i <= 10001; i++ {
		in.Users = append(in.Users, InputUser{Username: fmt.Sprintf("ch08_c1a%05d", i), Password: "Passw0rd1", Phone: fmt.Sprintf("139%08d", i)})
	}
	err := in.validate()
	if err == nil || !strings.Contains(err.Error(), "10000") {
		t.Fatalf("10001 用户应被上限 10000 拒绝，得到: %v", err)
	}
}

// 无效组合拒绝：accounts-only 提供 groupName 或 membersOut 任一即拒绝。
func TestAccountsOnlyRejectsGroupOrMembersCombo(t *testing.T) {
	base := func() *Input {
		in := &Input{Mode: ModeAccountsOnly, BatchID: "b", Endpoint: "http://127.0.0.1:1", RegisterEndpoint: "http://127.0.0.1:1", RegisterKeyEnv: "K"}
		in.Users = []InputUser{{Username: "ch08_c1a001", Password: "Passw0rd1", Phone: "13900000001"}}
		return in
	}
	withGroup := base()
	withGroup.GroupName = "ch08-some-group"
	if err := withGroup.validate(); err == nil {
		t.Fatal("accounts-only + groupName 应拒绝")
	}
	withMembers := base()
	withMembers.MembersOut = "/tmp/x/members.json"
	if err := withMembers.validate(); err == nil {
		t.Fatal("accounts-only + membersOut 应拒绝")
	}
}

// 未知 mode 本地拒绝（零网络）。
func TestAccountsOnlyUnknownModeRejected(t *testing.T) {
	in := &Input{Mode: "bulk", BatchID: "b", Endpoint: "http://127.0.0.1:1", RegisterEndpoint: "http://127.0.0.1:1", RegisterKeyEnv: "K", GroupName: "ch08-x"}
	in.Users = []InputUser{{Username: "ch08_c1a001", Password: "Passw0rd1", Phone: "13900000001"}}
	err := in.validate()
	if err == nil || !strings.Contains(err.Error(), "mode") {
		t.Fatalf("未知 mode 应被显式拒绝，得到: %v", err)
	}
}

// 模式切换零 HTTP 拒绝；原清单不变。两个方向各验一次。
func TestAccountsOnlyModeSwitchRefusedZeroHTTP(t *testing.T) {
	testKey(t)
	srv, f := startFake(t)
	dir := t.TempDir()

	// 方向 1：accounts-only 完成后，同批次改回缺省模式 → 拒绝
	in := accountsOnlyInput(t, dir, srv, 2, nil)
	if _, err := Run(in, testHosts, quietLog); err != nil {
		t.Fatalf("首轮 accounts-only 失败: %v", err)
	}
	statePath := in.StateFile
	before, err := os.ReadFile(statePath)
	if err != nil {
		t.Fatal(err)
	}
	regBefore, createsBefore := f.reg(), f.creates()

	legacy := writeInput(t, dir, srv, nil) // 缺省模式（10 人）
	legacy.BatchID = in.BatchID
	legacy.StateFile = statePath
	legacy.AccountsOut = in.AccountsOut
	legacy.SummaryOut = in.SummaryOut
	_, err = Run(legacy, testHosts, quietLog)
	if err == nil || !strings.Contains(err.Error(), "模式") {
		t.Fatalf("模式切换应零 HTTP 拒绝，得到: %v", err)
	}
	if f.reg() != regBefore || f.creates() != createsBefore {
		t.Fatal("模式切换拒绝不得产生任何 HTTP 请求")
	}
	after, err := os.ReadFile(statePath)
	if err != nil || string(after) != string(before) {
		t.Fatalf("原清单被改动: err=%v", err)
	}

	// 方向 2：缺省模式完成后，同批次改 accounts-only → 拒绝
	dir2 := t.TempDir()
	in2 := writeInput(t, dir2, srv, func(in *Input) { in.BatchID = "ch08-legacy-batch" })
	if _, err := Run(in2, testHosts, quietLog); err != nil {
		t.Fatalf("legacy 首轮失败: %v", err)
	}
	regBefore = f.reg()
	acc := accountsOnlyInput(t, dir2, srv, 2, func(in *Input) {
		in.BatchID = in2.BatchID
		in.StateFile = in2.StateFile
		in.AccountsOut = in2.AccountsOut
		in.SummaryOut = in2.SummaryOut
	})
	if _, err := Run(acc, testHosts, quietLog); err == nil || !strings.Contains(err.Error(), "模式") {
		t.Fatalf("缺省→accounts-only 切换应拒绝，得到: %v", err)
	}
	if f.reg() != regBefore {
		t.Fatal("反向切换拒绝不得产生 HTTP 请求")
	}
}

// 100 账号中服务端返回重复 UID → 停止并报告，不写输出。
func TestAccountsOnlyDuplicateUIDStops(t *testing.T) {
	testKey(t)
	srv, f := startFake(t)
	in := accountsOnlyInput(t, t.TempDir(), srv, 5, nil)
	f.mu.Lock()
	f.uidFor["ch08_c1a003"] = "3402552001" // 与 ch08_c1a001 将获得的 UID 相同
	f.mu.Unlock()

	_, err := Run(in, testHosts, quietLog)
	if err == nil || !strings.Contains(err.Error(), "UID 重复") {
		t.Fatalf("重复 UID 应停止并报告，得到: %v", err)
	}
	if _, serr := os.Stat(in.AccountsOut); !os.IsNotExist(serr) {
		t.Fatal("停止时不得写出账号 CSV")
	}
}

// 注册响应丢失（服务端已生效）+ 当轮登录网络失败 → 停止保持未决；
// 续接以真实登录采纳（零重复注册），完成 100 UID。
func TestAccountsOnlyResumeAfterRegisterResponseLost(t *testing.T) {
	testKey(t)
	srv, f := startFake(t)
	in := accountsOnlyInput(t, t.TempDir(), srv, 100, nil)
	f.mu.Lock()
	f.dropUser = "ch08_c1a050"
	f.loginTransportFor = "ch08_c1a050"
	f.mu.Unlock()

	if _, err := Run(in, testHosts, quietLog); err == nil {
		t.Fatal("响应丢失且当轮登录不可核实应停止")
	}
	if got := f.regOf("ch08_c1a050"); got != 1 {
		t.Fatalf("响应丢失用户的注册必须只有 1 次 POST，得到 %d", got)
	}
	f.mu.Lock()
	f.loginTransportFor = ""
	f.mu.Unlock()

	state, err := Run(in, testHosts, quietLog)
	if err != nil {
		t.Fatalf("续接应成功: %v", err)
	}
	if got := f.reg(); got != 100 {
		t.Fatalf("续接后总注册仍应 100（零重复），得到 %d", got)
	}
	if got := f.regOf("ch08_c1a050"); got != 1 {
		t.Fatalf("续接不得对未决用户重发注册，得到 %d", got)
	}
	seen := map[string]bool{}
	for i := range state.Users {
		if state.Users[i].UID == "" || seen[state.Users[i].UID] {
			t.Fatalf("续接后 UID 须完整且互异: [%d]=%+v", i, state.Users[i])
		}
		seen[state.Users[i].UID] = true
	}
	if len(seen) != 100 {
		t.Fatalf("UID 去重后应 100，得到 %d", len(seen))
	}
}

// 相同输入续跑：注册新增 0，全部真实登录复核，CSV/摘要字节一致。
func TestAccountsOnlyIdempotentRerun(t *testing.T) {
	testKey(t)
	srv, f := startFake(t)
	in := accountsOnlyInput(t, t.TempDir(), srv, 100, nil)
	if _, err := Run(in, testHosts, quietLog); err != nil {
		t.Fatalf("首轮失败: %v", err)
	}
	csv1, err := os.ReadFile(in.AccountsOut)
	if err != nil {
		t.Fatal(err)
	}
	sum1, err := os.ReadFile(in.SummaryOut)
	if err != nil {
		t.Fatal(err)
	}
	loginsAfterFirst := f.logins()

	if _, err := Run(in, testHosts, quietLog); err != nil {
		t.Fatalf("续跑失败: %v", err)
	}
	if got := f.reg(); got != 100 {
		t.Fatalf("续跑不得新增注册，总注册应仍 100，得到 %d", got)
	}
	if got := f.logins(); got != loginsAfterFirst+100 {
		t.Fatalf("续跑必须对全部 100 用户真实登录核对，得到 %d（期望 %d）", got, loginsAfterFirst+100)
	}
	csv2, _ := os.ReadFile(in.AccountsOut)
	sum2, _ := os.ReadFile(in.SummaryOut)
	if string(csv1) != string(csv2) || string(sum1) != string(sum2) {
		t.Fatal("续跑后 CSV/摘要字节应一致")
	}
}

// 缺省模式兼容：fingerprint 与旧算法逐字节一致；旧版清单（无 mode 字段）能以
// 缺省模式输入续接，accounts-only 输入则被拒绝。
func TestLegacyModeFingerprintAndStateCompat(t *testing.T) {
	in := writeInput(t, t.TempDir(), "http://127.0.0.1:1", nil) // Mode 缺省
	// 旧算法逐字节复算（mode 不参与）
	h := sha256.New()
	h.Write([]byte("dataprep-v1|"))
	h.Write([]byte(in.BatchID))
	h.Write([]byte("|"))
	h.Write([]byte(in.Endpoint))
	h.Write([]byte("|"))
	h.Write([]byte(in.RegisterEndpoint))
	h.Write([]byte("|"))
	h.Write([]byte(in.GroupName))
	h.Write([]byte("|"))
	for _, u := range in.Users {
		h.Write([]byte(u.Username))
		h.Write([]byte(","))
	}
	want := hex.EncodeToString(h.Sum(nil))
	if in.Fingerprint() != want {
		t.Fatalf("缺省模式 fingerprint 必须与既有算法一致: got=%s want=%s", in.Fingerprint(), want)
	}

	// 旧版清单 JSON（无 mode 字段）：缺省模式输入可续接
	single := writeInput(t, t.TempDir(), "http://127.0.0.1:1", func(in *Input) {
		in.Users = in.Users[:1]
	})
	oldState := map[string]any{
		"batchId": single.BatchID, "endpoint": single.Endpoint, "registerEndpoint": single.RegisterEndpoint,
		"inputFingerprint": single.Fingerprint(),
		"usernames":        []string{"ch08_s001"}, "groupName": single.GroupName,
		"users": []map[string]any{{"username": "ch08_s001", "registered": true, "uid": "3402552001", "uidVerified": true}},
		"friendPair": map[string]any{"userA": "ch08_s001"},
		"group":      map[string]any{"name": single.GroupName},
	}
	raw, _ := json.Marshal(oldState)
	statePath := filepath.Join(t.TempDir(), "state.json")
	if err := os.WriteFile(statePath, raw, 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := LoadState(statePath, single); err != nil {
		t.Fatalf("旧版清单应能以缺省模式续接: %v", err)
	}
	accountsMode := *single
	accountsMode.Mode = ModeAccountsOnly
	if _, err := LoadState(statePath, &accountsMode); err == nil {
		t.Fatal("旧缺省清单以 accounts-only 输入续接应被拒绝")
	}
}
