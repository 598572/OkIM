package internal

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func writeTempCSV(t *testing.T, content string) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "accounts.csv")
	if err := os.WriteFile(p, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	return p
}

// 账号加载：表头/注释/空行/序号脱敏（执行单 §6 必测项：账号输入）
func TestLoadAccountsPlain(t *testing.T) {
	p := writeTempCSV(t, "user1,pass1\nuser2,pass2\n# 注释\n\nuser3,pass3\n")
	accts, err := LoadAccounts(p, 3)
	if err != nil {
		t.Fatal(err)
	}
	if len(accts) != 3 {
		t.Fatalf("应加载 3 个账号，得到 %d", len(accts))
	}
	if accts[0].Username != "user1" || accts[2].Index != 2 {
		t.Fatalf("账号序号/内容不符: %+v", accts)
	}
}

func TestLoadAccountsHeaderSkipped(t *testing.T) {
	p := writeTempCSV(t, "username,password\nu1,p1\n")
	accts, err := LoadAccounts(p, 1)
	if err != nil {
		t.Fatal(err)
	}
	if len(accts) != 1 || accts[0].Username != "u1" {
		t.Fatalf("表头应被跳过: %+v", accts)
	}
}

func TestLoadAccountsRejectsDuplicate(t *testing.T) {
	p := writeTempCSV(t, "user1,pass1\nuser1,pass2\n")
	_, err := LoadAccounts(p, 2)
	if err == nil || !strings.Contains(err.Error(), "重复") {
		t.Fatalf("重复用户名应被拒绝: %v", err)
	}
}

func TestLoadAccountsRejectsInsufficient(t *testing.T) {
	p := writeTempCSV(t, "user1,pass1\n")
	_, err := LoadAccounts(p, 2)
	if err == nil || !strings.Contains(err.Error(), "不足") {
		t.Fatalf("数量不足应报错: %v", err)
	}
}

func TestLoadAccountsRejectsMissingFile(t *testing.T) {
	if _, err := LoadAccounts("/nonexistent/accounts.csv", 1); err == nil {
		t.Fatal("缺失文件应报错")
	}
}

// 凭据不泄露：String() 只含序号；错误信息里的用户名被打码
func TestAccountNeverLeaksCredentials(t *testing.T) {
	a := Account{Index: 7, Username: "secret_user", Password: "secret_pass"}
	if got := a.String(); got != "acct#7" {
		t.Fatalf("String() 应只含序号，得到 %s", got)
	}
	if got := maskUsername("secret_user"); strings.Contains(got, "secret_user") {
		t.Fatalf("maskUsername 不应包含完整用户名: %s", got)
	}
}
