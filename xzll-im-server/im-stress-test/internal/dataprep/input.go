// Package dataprep 实现压测数据准备的 HTTP 客户端工具（pressure-test-data-api-v1）：
// 经真实 HTTP 链路完成 注册 → 登录取 business UID → 首两人好友 → 建群 → 成员集合核验，
// 支持中断续接（不盲目重复创建），输出压测器可直接消费的账号 CSV 与群成员清单。
// 凭据卫生：账号密码/token/注册密钥不进入日志、报告与错误正文。
package dataprep

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"
)

// Input 准备输入（仓库外 0600 JSON 文件；示例不含真实凭据）。
type Input struct {
	// Mode 准备模式："" = 缺省 10 人好友/群模式（既有语义与指纹兼容）；
	// "accounts-only" = 仅账号准备（上限 100，跳过好友/群，无 members 输出）。
	Mode     string `json:"mode,omitempty"`
	BatchID  string `json:"batchId"`
	Endpoint string `json:"endpoint"` // 网关入口 base（nginx 8090），承载 登录/好友/群：/im-auth/... /im-business/...
	// RegisterEndpoint 注册专用入口 base（同一白名单）：直接指向 im-auth 服务源，
	// 注册路径为其 origin + /internal/test-data/users；密钥只发给该源。
	RegisterEndpoint string `json:"registerEndpoint"`
	// RegisterKeyEnv 注册专用密钥的环境变量名（只存引用，不存字面值）
	RegisterKeyEnv string `json:"registerKeyEnv"`
	// Users 初批固定 10 人（含群主 users[0]）
	Users []InputUser `json:"users"`
	// GroupName 建群群名（续接时参与群匹配核对）
	GroupName string `json:"groupName"`
	// 以下为输出/状态文件（必须为绝对路径、位于当前工作目录之外、互不相同）
	StateFile   string `json:"stateFile"`
	AccountsOut string `json:"accountsOut"`
	MembersOut  string `json:"membersOut"`
	SummaryOut  string `json:"summaryOut"`
}

// InputUser 单个准备用户。
type InputUser struct {
	Username string `json:"username"`
	Password string `json:"password"`
	Phone    string `json:"phone"`
}

// MaxUsers 初批上限（任务卡：首批明确上限 10 人）。
const MaxUsers = 10

// ModeAccountsOnly 仅账号准备模式（显式 mode 值）：上限 100、跳过好友/群、无 members 输出。
const ModeAccountsOnly = "accounts-only"

// MaxUsersAccountsOnly accounts-only 模式上限（C1-10000 万账号：仅注册+登录核对）。
const MaxUsersAccountsOnly = 10000

var (
	usernameRe = regexp.MustCompile(`^[a-zA-Z0-9_]{4,20}$`) // 与 UserServiceImpl.USERNAME_PATTERN 同源
	phoneRe    = regexp.MustCompile(`^1[3-9]\d{9}$`)        // 与 UserServiceImpl.PHONE_PATTERN 同源
	// UsernameNamespace 服务端测试命名空间（PressureTestGate.USERNAME_NAMESPACE 同源）
	UsernameNamespace = "ch08_"
)

// ValidUsername 校验用户名：现有格式约束 + ch08_ 测试命名空间。
func ValidUsername(u string) bool {
	return strings.HasPrefix(u, UsernameNamespace) && usernameRe.MatchString(u)
}

// validPassword 与 UserServiceImpl.PASSWORD_PATTERN 同源（Go 无 lookahead，拆为等价判定）：
// ≥8 位、含字母与数字、字符集 [A-Za-z0-9@$!%*?&]。
func validPassword(p string) bool {
	if len(p) < 8 {
		return false
	}
	hasLetter, hasDigit := false, false
	for _, r := range p {
		switch {
		case r >= 'a' && r <= 'z', r >= 'A' && r <= 'Z':
			hasLetter = true
		case r >= '0' && r <= '9':
			hasDigit = true
		case strings.ContainsRune("@$!%*?&", r):
		default:
			return false
		}
	}
	return hasLetter && hasDigit
}

// LoadInput 读取并校验准备输入（本地校验：格式/数量/命名空间/路径/权限/互异）。
func LoadInput(path string) (*Input, error) {
	st, err := os.Stat(path)
	if err != nil {
		return nil, fmt.Errorf("准备输入不可读: %w", err)
	}
	// 凭据文件必须 0600 普通文件
	if !st.Mode().IsRegular() {
		return nil, &PolicyError{Reason: fmt.Sprintf("准备输入必须是普通文件: %s", path)}
	}
	if st.Mode().Perm() != 0o600 {
		return nil, &PolicyError{Reason: fmt.Sprintf("准备输入权限必须 0600，实际 %o: %s", st.Mode().Perm(), path)}
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("准备输入读取失败: %w", err)
	}
	var in Input
	if err := json.Unmarshal(data, &in); err != nil {
		return nil, fmt.Errorf("准备输入 JSON 解析失败: %w", err)
	}
	if err := in.validate(); err != nil {
		return nil, err
	}
	if err := in.validatePathsWith(path); err != nil {
		return nil, err
	}
	return &in, nil
}

func (in *Input) validate() error {
	if strings.TrimSpace(in.BatchID) == "" {
		return fmt.Errorf("batchId 缺失")
	}
	// 模式路由（C1-100-A）：缺省=原 10 人好友/群模式；accounts-only=仅账号（上限 100）；
	// 未知值本地拒绝（零网络）。
	switch in.Mode {
	case "":
		if len(in.Users) < 1 || len(in.Users) > MaxUsers {
			return fmt.Errorf("users 数量须在 [1,%d]，得到 %d", MaxUsers, len(in.Users))
		}
	case ModeAccountsOnly:
		if len(in.Users) < 1 || len(in.Users) > MaxUsersAccountsOnly {
			return fmt.Errorf("accounts-only users 数量须在 [1,%d]，得到 %d", MaxUsersAccountsOnly, len(in.Users))
		}
		if strings.TrimSpace(in.GroupName) != "" {
			return fmt.Errorf("accounts-only 模式不得提供 groupName（无效组合）")
		}
		if strings.TrimSpace(in.MembersOut) != "" {
			return fmt.Errorf("accounts-only 模式不得提供 membersOut（无效组合；本模式不产生 members 输出）")
		}
	default:
		return fmt.Errorf("未知 mode %q（允许：缺省 / %q）", in.Mode, ModeAccountsOnly)
	}
	seenUser, seenPhone := map[string]bool{}, map[string]bool{}
	for i, u := range in.Users {
		if !ValidUsername(u.Username) {
			return fmt.Errorf("users[%d].username %q 不合法（须 ch08_ 前缀且满足服务端 4-20 位字母数字下划线）", i, u.Username)
		}
		if !validPassword(u.Password) {
			return fmt.Errorf("users[%d] 密码不合法（≥8 位且同时含字母与数字，字符集 [A-Za-z0-9@$!%%*?&]）", i)
		}
		if !phoneRe.MatchString(u.Phone) {
			return fmt.Errorf("users[%d] 手机号不合法（^1[3-9]\\d{9}$）", i)
		}
		if seenUser[u.Username] {
			return fmt.Errorf("users[%d] 用户名重复", i)
		}
		if seenPhone[u.Phone] {
			return fmt.Errorf("users[%d] 手机号重复", i)
		}
		seenUser[u.Username] = true
		seenPhone[u.Phone] = true
	}
	if in.Mode != ModeAccountsOnly && strings.TrimSpace(in.GroupName) == "" {
		return fmt.Errorf("groupName 缺失")
	}
	if strings.TrimSpace(in.RegisterKeyEnv) == "" {
		return fmt.Errorf("registerKeyEnv 缺失（密钥只允许环境变量引用）")
	}
	if in.Endpoint == "" {
		return fmt.Errorf("endpoint 缺失")
	}
	if in.RegisterEndpoint == "" {
		return fmt.Errorf("registerEndpoint 缺失（注册专用源；密钥只发给该源）")
	}
	return nil
}

// validatePaths 输出/状态路径校验（不含输入文件）：绝对路径、位于当前工作目录之外、
// 彼此互异、按模式检查必填性。Run 在任何 HTTP 之前调用（零 HTTP 拒绝）。
func (in *Input) validatePaths() error {
	cwd, _ := os.Getwd()
	paths := map[string]string{
		"stateFile":   in.StateFile,
		"accountsOut": in.AccountsOut,
		"membersOut":  in.MembersOut,
		"summaryOut":  in.SummaryOut,
	}
	cleaned := map[string]string{}
	for name, p := range paths {
		if p == "" {
			// 仅 accounts-only 允许省略 membersOut（本模式不产生该输出）；
			// 默认完整模式缺成员路径必须在此拒绝（零 HTTP），不得放行到真实操作后。
			if name == "membersOut" && in.Mode == ModeAccountsOnly {
				continue
			}
			return fmt.Errorf("%s 缺失（必须为绝对路径）", name)
		}
		if !filepath.IsAbs(p) {
			return fmt.Errorf("%s 必须为绝对路径: %q", name, p)
		}
		if rel, err := filepath.Rel(cwd, p); err == nil && !strings.HasPrefix(rel, "..") {
			return &PolicyError{Reason: fmt.Sprintf("%s 必须位于仓库/工作目录之外（凭据与产物不入库）: %s", name, p)}
		}
		abs, _ := filepath.Abs(p)
		if other, dup := cleaned[abs]; dup {
			return &PolicyError{Reason: fmt.Sprintf("路径互异约束失败：%s 与 %s 指向同一文件（%s）", name, other, p)}
		}
		cleaned[abs] = name
	}
	return nil
}

// validatePathsWith 输出/状态路径校验 + 输入文件（绝对、cwd 外、与输出互异）。
func (in *Input) validatePathsWith(inputPath string) error {
	if err := in.validatePaths(); err != nil {
		return err
	}
	cwd, _ := os.Getwd()
	if !filepath.IsAbs(inputPath) {
		return fmt.Errorf("inputPath 必须为绝对路径: %q", inputPath)
	}
	if rel, err := filepath.Rel(cwd, inputPath); err == nil && !strings.HasPrefix(rel, "..") {
		return &PolicyError{Reason: fmt.Sprintf("inputPath 必须位于仓库/工作目录之外（凭据与产物不入库）: %s", inputPath)}
	}
	absIn, _ := filepath.Abs(inputPath)
	for _, p := range []string{in.StateFile, in.AccountsOut, in.MembersOut, in.SummaryOut} {
		if p == "" {
			continue
		}
		if abs, _ := filepath.Abs(p); abs == absIn {
			return &PolicyError{Reason: fmt.Sprintf("路径互异约束失败：inputPath 与输出指向同一文件（%s）", inputPath)}
		}
	}
	return nil
}

// Fingerprint 输入绑定指纹（非秘密部分）：续接时与批次清单核对，
// endpoint/注册源/用户名及顺序人数/群名任一变化即拒绝（零 HTTP）。
// 密码变化由续接登录核实自然拦截（登录失败→停止）。
// 缺省模式的指纹与既有算法逐字节一致（mode 段仅在显式模式时参与）。
func (in *Input) Fingerprint() string {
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
	if in.Mode != "" {
		h.Write([]byte("|mode=" + in.Mode))
	}
	return hex.EncodeToString(h.Sum(nil))
}

// PolicyError 保护策略拒绝（白名单/权限/路径），独立退出码呈现。
type PolicyError struct{ Reason string }

func (e *PolicyError) Error() string { return e.Reason }
