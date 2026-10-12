package dataprep

// C1-10000 定向测试：accounts-only 万账号并发准备——
//   - 上限 10000（10001 拒绝，零网络）；
//   - 固定 8 worker + 全局 20 req/s（注册+登录共享限速），每用户恰一次注册 POST；
//   - journal 持久化：attempted 先于 POST、损坏拒绝续接（仅容忍截断末行）、
//     registered 只登记事实（UIDVerified 由本轮真实登录产生）；
//   - 续跑：未决恢复零重复 POST、已注册账号每轮恰一次真实登录核对。

import (
	"encoding/json"
	"fmt"
	"os"
	"strings"
	"testing"
	"time"
)

func accountsInput(t *testing.T, dir string, endpoint string, n int, prefix string, mutate func(*Input)) *Input {
	t.Helper()
	in := writeInput(t, dir, endpoint, func(in *Input) {
		in.Mode = ModeAccountsOnly
		in.GroupName = ""
		in.MembersOut = ""
		in.Users = nil
		for i := 1; i <= n; i++ {
			in.Users = append(in.Users, InputUser{
				Username: fmt.Sprintf("%s%04d", prefix, i),
				Password: fmt.Sprintf("Passw0rd%04d", i),
				Phone:    fmt.Sprintf("137%08d", i),
			})
		}
		if mutate != nil {
			mutate(in)
		}
	})
	return in
}

func TestAccountsOnlyCap10000Rejects10001(t *testing.T) {
	in := &Input{Mode: ModeAccountsOnly, BatchID: "b", Endpoint: "http://127.0.0.1:1",
		RegisterEndpoint: "http://127.0.0.1:1", RegisterKeyEnv: "K"}
	for i := 1; i <= 10001; i++ {
		in.Users = append(in.Users, InputUser{
			Username: fmt.Sprintf("ch08_c1b%05d", i), Password: "Passw0rd1", Phone: fmt.Sprintf("136%08d", i)})
	}
	err := in.validate()
	if err == nil || !strings.Contains(err.Error(), "10000") {
		t.Fatalf("10001 应被上限 10000 拒绝，得到: %v", err)
	}
}

// 并发正确性 + 限速：40 用户 = 80 次请求 @20rps → ≥3.8s；每人注册恰 1 次；全员核验。
func TestAccountsOnlyConcurrentRegisterOnceAndRate(t *testing.T) {
	testKey(t)
	srv, f := startFake(t)
	const n = 40
	in := accountsInput(t, t.TempDir(), srv, n, "ch08_c1b", nil)
	start := time.Now()
	state, err := Run(in, testHosts, quietLog)
	took := time.Since(start)
	if err != nil {
		t.Fatalf("并发准备失败: %v", err)
	}
	if got := f.reg(); got != n {
		t.Fatalf("注册应恰 %d 次，得到 %d", n, got)
	}
	if got := f.logins(); got != n {
		t.Fatalf("登录核对应恰 %d 次，得到 %d", n, got)
	}
	for i := 1; i <= n; i++ {
		u := fmt.Sprintf("ch08_c1b%04d", i)
		if c := f.regOf(u); c != 1 {
			t.Fatalf("%s 注册次数=%d，应为 1", u, c)
		}
	}
	if took < 3800*time.Millisecond {
		t.Fatalf("80 次请求 @20rps 至少 3.8s，实际 %v（限速未生效）", took)
	}
	seen := map[string]bool{}
	for i := range state.Users {
		if !state.Users[i].Registered || !state.Users[i].UIDVerified || seen[state.Users[i].UID] {
			t.Fatalf("用户 [%d] 状态不完整: %+v", i, state.Users[i])
		}
		seen[state.Users[i].UID] = true
	}
}

// 续跑：响应丢失+当轮登录不可核实 → 停止保持未决；续接采纳（零重复 POST）。
func TestAccountsOnlyJournalResumeUndetermined(t *testing.T) {
	testKey(t)
	srv, f := startFake(t)
	in := accountsInput(t, t.TempDir(), srv, 20, "ch08_c1c", nil)
	f.mu.Lock()
	f.dropUser = "ch08_c1c0003"
	f.loginTransportFor = "ch08_c1c0003"
	f.mu.Unlock()
	if _, err := Run(in, testHosts, quietLog); err == nil {
		t.Fatal("未决应停止")
	}
	if got := f.regOf("ch08_c1c0003"); got != 1 {
		t.Fatalf("未决用户注册应恰 1 次，得到 %d", got)
	}
	f.mu.Lock()
	f.loginTransportFor = ""
	f.mu.Unlock()
	state, err := Run(in, testHosts, quietLog)
	if err != nil {
		t.Fatalf("续接应成功: %v", err)
	}
	if got := f.reg(); got != 20 {
		t.Fatalf("总注册应仍 20（零重复），得到 %d", got)
	}
	if got := f.regOf("ch08_c1c0003"); got != 1 {
		t.Fatalf("续接不得对未决用户重发注册，得到 %d", got)
	}
	if len(state.Users) != 20 || !state.Users[2].UIDVerified {
		t.Fatalf("续接后状态不完整: %+v", state.Users[2])
	}
}

// journal 损坏（非截断末行的坏行）→ 零 HTTP 拒绝续接。
func TestAccountsOnlyJournalCorruptRejected(t *testing.T) {
	testKey(t)
	srv, f := startFake(t)
	in := accountsInput(t, t.TempDir(), srv, 5, "ch08_c1d", nil)
	// 预置合法 state（与输入同绑定：5 用户）+ 损坏 journal（中间坏行）
	users := make([]map[string]any, 0, 5)
	names := make([]string, 0, 5)
	for i := 1; i <= 5; i++ {
		name := fmt.Sprintf("ch08_c1d%04d", i)
		names = append(names, name)
		users = append(users, map[string]any{"username": name})
	}
	st := map[string]any{
		"batchId": in.BatchID, "endpoint": in.Endpoint, "registerEndpoint": in.RegisterEndpoint,
		"mode": "accounts-only", "inputFingerprint": in.Fingerprint(),
		"usernames": names, "groupName": "",
		"users": users,
	}
	raw, _ := json.Marshal(st)
	if err := os.WriteFile(in.StateFile, raw, 0o600); err != nil {
		t.Fatal(err)
	}
	journal := in.StateFile + ".journal"
	if err := os.WriteFile(journal, []byte("{\"u\":\"ch08_c1d0001\",\"m\":\"attempted\"}\n垃圾行{{{\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	before := f.reg()
	_, err := Run(in, testHosts, quietLog)
	if err == nil || !strings.Contains(err.Error(), "损坏") {
		t.Fatalf("journal 损坏应拒绝续接，得到: %v", err)
	}
	if f.reg() != before {
		t.Fatal("损坏 journal 应零 HTTP 拒绝")
	}
}

// 仅末行截断（部分写入）→ 容忍：截断用户按 fresh 重新登记注册；
// journal 已声明的服务端事实（0001 已注册、0002 attempted 且服务端已生效）不重复 POST，
// 分别经最终登录核对 / 未决登录采纳恢复。attempted 但服务端无此账号属于伪造状态
// （真实时序下 attempted 行只在 POST 前一瞬写入），按不变量停止而非重发。
func TestAccountsOnlyJournalTruncatedLastLineTolerated(t *testing.T) {
	testKey(t)
	srv, f := startFake(t)
	in := accountsInput(t, t.TempDir(), srv, 3, "ch08_c1e", nil)
	// 服务端预置 journal 声明的已生效事实：0001 已注册（uid 9001）、
	// 0002 注册已落库但 journal 只写到 attempted（进程在 POST 后、registered 落盘前中断）
	f.mu.Lock()
	f.registered["ch08_c1e0001"] = "Passw0rd0001"
	f.uids["ch08_c1e0001"] = "9001"
	f.registered["ch08_c1e0002"] = "Passw0rd0002"
	f.uids["ch08_c1e0002"] = "9002"
	f.mu.Unlock()
	st := map[string]any{
		"batchId": in.BatchID, "endpoint": in.Endpoint, "registerEndpoint": in.RegisterEndpoint,
		"mode": "accounts-only", "inputFingerprint": in.Fingerprint(),
		"usernames": []string{"ch08_c1e0001", "ch08_c1e0002", "ch08_c1e0003"}, "groupName": "",
		"users": []map[string]any{
			{"username": "ch08_c1e0001"},
			{"username": "ch08_c1e0002"},
			{"username": "ch08_c1e0003"},
		},
	}
	raw, _ := json.Marshal(st)
	if err := os.WriteFile(in.StateFile, raw, 0o600); err != nil {
		t.Fatal(err)
	}
	journal := in.StateFile + ".journal"
	// 前两行合法（0001 已注册、0002 attempted 未决），第三行（0003）被截断
	content := "{\"u\":\"ch08_c1e0001\",\"m\":\"registered\",\"uid\":\"9001\"}\n" +
		"{\"u\":\"ch08_c1e0002\",\"m\":\"attempted\"}\n" +
		"{\"u\":\"ch08_c1e0003\",\"m\":\"regist"
	if err := os.WriteFile(journal, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	state, err := Run(in, testHosts, quietLog)
	if err != nil {
		t.Fatalf("截断末行应被容忍并续接: %v", err)
	}
	if got := f.reg(); got != 1 {
		t.Fatalf("仅 0003 应重新注册（0001 零 POST、0002 未决零 POST），得到 %d", got)
	}
	for _, u := range []string{"ch08_c1e0001", "ch08_c1e0002"} {
		if got := f.regOf(u); got != 0 {
			t.Fatalf("%s 不得再 POST（实际 %d）", u, got)
		}
	}
	if got := state.Users[1].UID; got != "9002" {
		t.Fatalf("0002 应经未决登录采纳服务端 UID 9002，得到 %q", got)
	}
	seen := map[string]bool{}
	for _, u := range state.Users {
		if !u.Registered || !u.UIDVerified || seen[u.UID] {
			t.Fatalf("续接后状态不完整: %+v", u)
		}
		seen[u.UID] = true
	}
}

func TestAccountsOnlyCap10001ZeroHTTP(t *testing.T) {
	testKey(t)
	srv, f := startFake(t)
	in := accountsInput(t, t.TempDir(), srv, 10001, "ch08_c1g", nil)
	if _, err := Run(in, testHosts, quietLog); err == nil {
		t.Fatal("10001 用户应拒绝")
	}
	if f.reg() != 0 || f.logins() != 0 {
		t.Fatalf("上限拒绝必须零 HTTP: reg=%d login=%d", f.reg(), f.logins())
	}
}
