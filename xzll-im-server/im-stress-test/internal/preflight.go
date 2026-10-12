package internal

import "fmt"

// PreflightResult 预检结果：只读校验 + 资源/时长预算估算，不登录、不建连、不改环境。
type PreflightResult struct {
	Err               error
	AccountCount      int
	EstimatedMessages int
	EstimatedEvents   int
	EstimatedDuration string
	Lines             []string // 输出行（CLI 直接打印）
}

// Preflight 校验账号文件与配置可运行性（08 §6：--preflight 不触碰真实环境）。
// 函数签名不包含任何登录/拨号依赖——结构上无法发起网络请求。
func Preflight(prof *Profile) PreflightResult {
	res := PreflightResult{}
	fail := func(err error) PreflightResult {
		res.Err = err
		return res
	}
	accounts, err := LoadAccounts(prof.AccountsFile, prof.Connections)
	if err != nil {
		return fail(err)
	}
	res.AccountCount = len(accounts)
	if len(accounts) < prof.Connections {
		return fail(fmt.Errorf("账号数量不足：需要 %d，实有 %d", prof.Connections, len(accounts)))
	}
	res.EstimatedMessages = prof.EstimatedPlanMessages()
	res.EstimatedEvents = prof.EstimatedEvents()
	res.EstimatedDuration = prof.EstimatedDuration().String()
	// R07-4：预计规模对预算的先验比较——计划条数/事件规模（含群 fanout）超预算
	// 必须在预检拒绝，而不是运行后回放阶段才发现；预算硬上界见 profile.go（E1 可解释上限）。
	if res.EstimatedMessages > prof.MaxPlanEntries {
		return fail(fmt.Errorf("预计计划条数 %d 超过 maxPlanEntries 预算 %d（压低速率/时长或经批准提高预算；硬上界 %d）",
			res.EstimatedMessages, prof.MaxPlanEntries, hardMaxPlanEntries))
	}
	if res.EstimatedEvents > prof.MaxReplayEvents {
		return fail(fmt.Errorf("预计事件规模 %d（发送侧+接收侧含群 fanout）超过 maxReplayEvents 预算 %d（压低速率/时长/群规模或经批准提高预算；硬上界 %d）",
			res.EstimatedEvents, prof.MaxReplayEvents, hardMaxReplayEvents))
	}
	res.Lines = []string{
		fmt.Sprintf("scenarioId=%s clientModel=%s calibrationRun=%v", prof.ScenarioID, prof.ClientModel, prof.CalibrationRun),
		fmt.Sprintf("target=%s authBase=%s", prof.Target, prof.AuthBase),
		fmt.Sprintf("connections=%d rampUpPerSec=%d", prof.Connections, prof.RampUpPerSec),
		fmt.Sprintf("accounts=%d（仓库外文件，凭据不入库）", res.AccountCount),
		fmt.Sprintf("messages≈%d events≈%d 预计时长=%s（上限 600s）", res.EstimatedMessages, res.EstimatedEvents, res.EstimatedDuration),
		fmt.Sprintf("预算：maxPlanEntries=%d maxReplayEvents=%d", prof.MaxPlanEntries, prof.MaxReplayEvents),
		"preflight 不登录、不建连、不修改环境",
	}
	return res
}
