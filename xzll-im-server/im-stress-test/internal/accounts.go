package internal

import (
	"fmt"
	"os"
	"strings"
)

// 隔离压测账号（安全约束：日志与回执只允许出现账号序号 acct#n，不出现用户名/密码/token）。
type Account struct {
	Index    int
	Username string
	Password string
}

// String 刻意只含序号，防误打印凭据。
func (a Account) String() string { return fmt.Sprintf("acct#%d", a.Index) }

// LoadAccounts 从仓库外 CSV 加载账号（每行 username,password）。
// - 支持可选表头行 username,password；空行与 # 注释行跳过；
// - 用户名重复视为配置错误；
// - 数量不足 expectedMin 直接报错（每个并发连接必须使用独立账号，避免单设备互踢）。
func LoadAccounts(csvPath string, expectedMin int) ([]Account, error) {
	data, err := os.ReadFile(csvPath)
	if err != nil {
		return nil, fmt.Errorf("ACCOUNTS_CSV 不可读：%s（账号文件必须在仓库外、权限 600，由运行方提供）: %w", csvPath, err)
	}
	lines := strings.Split(string(data), "\n")
	rows := make([]string, 0, len(lines))
	for _, l := range lines {
		l = strings.TrimSpace(l)
		if l == "" || strings.HasPrefix(l, "#") {
			continue
		}
		rows = append(rows, l)
	}
	if len(rows) > 0 && strings.EqualFold(rows[0], "username,password") {
		rows = rows[1:]
	}
	accounts := make([]Account, 0, len(rows))
	seen := map[string]bool{}
	for i, line := range rows {
		cols := strings.Split(line, ",")
		if len(cols) < 2 || strings.TrimSpace(cols[0]) == "" || strings.TrimSpace(cols[1]) == "" {
			return nil, fmt.Errorf("账号文件第 %d 行格式错误，应为 username,password", i+1)
		}
		u := strings.TrimSpace(cols[0])
		if seen[u] {
			return nil, fmt.Errorf("账号文件存在重复用户名：%s 的序号未知，拒绝加载", maskUsername(u))
		}
		seen[u] = true
		accounts = append(accounts, Account{Index: i, Username: u, Password: strings.TrimSpace(cols[1])})
	}
	if len(accounts) < expectedMin {
		return nil, fmt.Errorf("账号数量不足：需要 %d，实有 %d（%s）", expectedMin, len(accounts), csvPath)
	}
	return accounts, nil
}

// maskUsername 用于错误信息：只保留前 2 字符 + 长度，避免完整用户名进日志。
func maskUsername(u string) string {
	if len(u) <= 2 {
		return "**"
	}
	return fmt.Sprintf("%s***(len=%d)", u[:2], len(u))
}
