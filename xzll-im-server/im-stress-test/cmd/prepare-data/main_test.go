package main

// C1-100-A round2：CLI 入口测试——真实 LoadInput → -preflight 链（零网络）。
// 覆盖：100 账号 accounts-only（省略群字段）通过；101 用户/未知 mode/accounts-only
// 带群字段/默认模式缺 membersOut 拒绝。端点使用白名单主机，preflight 分支不发起
// 任何网络请求（本地校验后直接返回）。

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// writeCLIInput 落一份 0600 输入文件（输出路径都在 t.TempDir：绝对、cwd 之外、互异）。
func writeCLIInput(t *testing.T, mode string, users int, withGroup bool, dropMembers bool) string {
	t.Helper()
	type u struct {
		Username string `json:"username"`
		Password string `json:"password"`
		Phone    string `json:"phone"`
	}
	in := map[string]any{
		"batchId":          "ch08-cli-test",
		"endpoint":         "http://192.168.1.101:8090",
		"registerEndpoint": "http://192.168.1.131:18082",
		"registerKeyEnv":   "DATAPREP_CLI_TEST_KEY",
	}
	list := make([]u, 0, users)
	for i := 1; i <= users; i++ {
		list = append(list, u{
			Username: fmt.Sprintf("ch08_c1a%03d", i),
			Password: fmt.Sprintf("Passw0rd%03d", i),
			Phone:    fmt.Sprintf("139%08d", i),
		})
	}
	in["users"] = list
	if mode != "" {
		in["mode"] = mode
	}
	if withGroup {
		in["groupName"] = "ch08-cli-group"
	}
	dir := t.TempDir()
	in["stateFile"] = filepath.Join(dir, "state.json")
	in["accountsOut"] = filepath.Join(dir, "accounts.csv")
	in["summaryOut"] = filepath.Join(dir, "summary.json")
	if !dropMembers {
		in["membersOut"] = filepath.Join(dir, "members.json")
	}
	data, err := json.Marshal(in)
	if err != nil {
		t.Fatal(err)
	}
	p := filepath.Join(t.TempDir(), "prepare.json")
	if err := os.WriteFile(p, data, 0o600); err != nil {
		t.Fatal(err)
	}
	return p
}

// runCLI 捕获 stdout 并返回 run() 的真实退出码。
func runCLI(t *testing.T, args ...string) (int, string) {
	t.Helper()
	t.Setenv("DATAPREP_CLI_TEST_KEY", "cli-test-key")
	r, w, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	old := os.Stdout
	os.Stdout = w
	outCh := make(chan string, 1)
	go func() {
		b, _ := io.ReadAll(r)
		outCh <- string(b)
	}()
	code := run(args)
	w.Close()
	os.Stdout = old
	return code, <-outCh
}

func TestCLIPreflightAccountsOnly100(t *testing.T) {
	p := writeCLIInput(t, "accounts-only", 100, false, true)
	code, out := runCLI(t, "-input", p, "-preflight")
	if code != 0 {
		t.Fatalf("100 账号 accounts-only 预检应通过（exit 0），得到 %d: %s", code, out)
	}
	if !strings.Contains(out, "mode=accounts-only") || !strings.Contains(out, "users=100") {
		t.Fatalf("预检应显示 mode 与 users=100: %s", out)
	}
}

func TestCLIPreflightRejectsInvalidInputs(t *testing.T) {
	cases := []struct {
		name        string
		mode        string
		users       int
		withGroup   bool
		dropMembers bool
		wantInMsg   []string
	}{
		{"10001用户超上限", "accounts-only", 10001, false, true, []string{"10000"}},
		{"未知mode", "bulk", 2, false, true, []string{"mode"}},
		{"accountsOnly带群字段", "accounts-only", 2, true, true, []string{"groupName"}},
		{"默认模式缺membersOut", "", 10, true, true, []string{"membersOut"}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			p := writeCLIInput(t, c.mode, c.users, c.withGroup, c.dropMembers)
			code, out := runCLI(t, "-input", p, "-preflight")
			if code == 0 {
				t.Fatalf("%s 应拒绝（非 0），得到 0: %s", c.name, out)
			}
			for _, want := range c.wantInMsg {
				if !strings.Contains(out, want) {
					t.Fatalf("%s 拒绝信息应包含 %q: %s", c.name, want, out)
				}
			}
		})
	}
}
