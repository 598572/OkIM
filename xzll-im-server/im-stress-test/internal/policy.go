package internal

import "fmt"

// 安全策略（纯逻辑，可单测）：
// - 目标白名单：单机直连 131/132/200:10001 与三节点 Nginx 101:8090；
// - 连接数硬上限 200000：作者批准十万连接目标（ch08 十万连接阶段，2026-09-09，原 100000）；
//   2026-09-18 作者批准"15 万连接 + 1.5 万单聊 / 15 万连接 + 500人群×100条/s"组合摸高，上限放宽至 200000；
// - 登录入口白名单：凭据只允许发往白名单主机，防止账号发往错误目标。
const (
	MaxConnections = 200000
)

var (
	AllowedTargets = map[string]bool{
		"192.168.1.131:10001": true, // 直连 131 im-connect
		"192.168.1.132:10001": true, // 直连 132 im-connect（十万连接阶段放开）
		"192.168.1.200:10001": true, // 直连 200 im-connect（第三实例，作者批准同机发压）
		"192.168.1.101:8090":  true, // 三节点入口：Nginx（后端 131+132+200 im-connect）
	}

	AllowedAuthBases = map[string]bool{
		"http://192.168.1.101:8090": true,
	}
)

// PolicyViolationError 保护策略违规（CLI 映射独立退出码）。
type PolicyViolationError struct{ Msg string }

func (e *PolicyViolationError) Error() string { return e.Msg }

// ValidatePolicy 校验目标/连接数/登录入口，违规返回错误（调用方必须 fail-fast）。
func ValidatePolicy(targets []string, connections int, authBase string) error {
	for _, t := range targets {
		if !AllowedTargets[t] {
			return &PolicyViolationError{Msg: fmt.Sprintf("目标 %s 不在压测白名单内（允许：%v），拒绝运行", t, allowedTargetList())}
		}
	}
	if connections < 1 {
		return fmt.Errorf("连接数必须 >= 1，收到 %d", connections)
	}
	if connections > MaxConnections {
		return &PolicyViolationError{Msg: fmt.Sprintf("连接数 %d 超过当前环境上限 %d（冒烟阶段硬限制，不自动放宽；放开需人工批准并修改 policy.go）",
			connections, MaxConnections)}
	}
	if !AllowedAuthBases[authBase] {
		return &PolicyViolationError{Msg: fmt.Sprintf("AUTH_BASE %s 不在登录入口白名单内（允许：%v）。凭据只允许发往白名单主机，拒绝运行",
			authBase, allowedAuthBaseList())}
	}
	return nil
}

func allowedTargetList() []string {
	return []string{"192.168.1.131:10001", "192.168.1.132:10001", "192.168.1.200:10001", "192.168.1.101:8090"}
}

func allowedAuthBaseList() []string {
	return []string{"http://192.168.1.101:8090"}
}
