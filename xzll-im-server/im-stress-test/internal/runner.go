package internal

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"math/rand"
	"runtime"
	"runtime/debug"
	"sort"
	"sync"
	"sync/atomic"
	"time"
)

// C1-10000：建连爬坡并发/启动速率上限（有界并发，不启动 1 万个常驻 goroutine）
const (
	maxRampWorkers      = 512 // v70：64 workers × 登录链路并发延迟 ≈ 50/s 封顶；放宽以测真实建连能力
	maxRampStartsPerSec = 5000 // v69：50/s 是十万连接爬坡 33 分钟的元凶；Netty/nginx 每秒可吃数千建连，放宽到 5000/s
)

// 场景运行器：C1/M1/G1 共享生命周期（07 §3.2）——
// 建连爬坡 → 负载（预热+稳态，每 10s 窗口采样在线量）→ 停发收尾（接收/ACK 继续）
// → 关连接 → 清理核对 → 事件回放对账 → 判定 → summary.json。
// 登录与建连可注入（本地假集群测试；生产用 DefaultDeps 真实登录）。
//
// R07 生命周期不变量：
//   - 阶段时钟主导：warmup+steady 必须真实走满，调度器结束（含 C1 空计划）不替代阶段时钟；
//   - 总时限（默认 maxTotalRunSeconds，测试可注入短限）由实际时钟执行，覆盖登录/建连/
//     爬坡/发送/收尾/清理；取消来源：调用者 ctx / SIGTERM / 总时限；
//   - 事件证据链任何损坏（关闭/flush/回放失败、预算超限）都进入报告与 outcome，不得 PASS。

// RunnerDeps 注入面。
type RunnerDeps struct {
	Login func(ctx context.Context, username, password string) (*LoginResult, error)
	Dial  func(ctx context.Context, target string, uid int64, token string) (*WSClient, error)

	// 以下为故障注入面（仅测试使用；nil = 默认实现）：
	MakeEventLog func(dir string, opts EventLogOptions) (*EventLog, error) // 模拟 IO 失败
	ReplayEvents func(dir string, fn func(Event) error) error              // 模拟截断分片/统计回放调用
	WriteSummary func(runDir string, rep *RunReport) error                 // 模拟 summary 写失败
}

// DefaultDeps 生产依赖：真实登录（ctx 感知）+ 真实 WebSocket 建连（握手有界）。
func DefaultDeps(authBase, deviceType string) RunnerDeps {
	lc := NewDefaultLoginClient(authBase, deviceType)
	return RunnerDeps{
		Login: lc.LoginCtx,
		Dial: func(ctx context.Context, target string, uid int64, token string) (*WSClient, error) {
			return NewWSClientContext(ctx, target, uid, token, nil)
		},
	}
}

// CleanupResult 清理核对结果（07 §7：资源回收）。
type CleanupResult struct {
	PendingEmpty      bool // C2C 在途表清空
	GroupSlotsEmpty   bool // 群等待槽清空
	TimersStopped     bool // R3：全部等待定时器已停止（含已解析出表项，经 UnstoppedWaitTimers 核对）
	ConnectionsClosed int  // 已关闭连接数（Done 全部关闭）
	AbnormalClosed    int64
}

// reportSchemaVersion 当前报告契约版本（08 §8：字段意义改变须升版）。
//
// v2（R07/R2 轮）相对 v1 的变化：
//   - Ack*/Delivery*/SchedDelay* 分位数由数字改为可 null（零样本=样本缺失，不以 0 冒充）；
//   - 新增稳态 cohort 字段（Steady*：验收口径）与全程字段并存——
//     scheduled/started/confirmed/unsettled/ConfirmRate/RawDupRate 为全程观测，
//     Steady*/SteadyDupRate/PostDeadlineRecvEvents 为稳态验收口径；单位：ms；
//   - 新增 evidenceError（事件证据链失败原因）与 stopReason=deadline（总时限）；
//   - windows（含 windows.jsonl）两字段同为窗口差值（v1 的 started 为累计值）。
//
// 历史 v1 报告不按新口径解读。
const reportSchemaVersion = 2

// RunReport summary.json 载荷（schemaVersion 见 reportSchemaVersion，07 §8）。
type RunReport struct {
	SchemaVersion     int              `json:"schemaVersion"`
	RunID             string           `json:"runId"`
	ScenarioID        string           `json:"scenarioId"`
	Calibration       bool             `json:"calibrationRun"`
	ClientModel       string           `json:"clientModel"`
	Topology          string           `json:"topology"`
	ProfileHash       string           `json:"profileHash,omitempty"`
	PhaseTimes        map[string]int64 `json:"phaseTimes"`
	Conn              ConnectionStats  `json:"connection"`
	Scheduled         int64            `json:"scheduled"`
	Started           int64            `json:"started"`
	WireWritten       int64            `json:"wireWritten"`
	NotStarted        int64            `json:"notStarted"`
	Confirmed         int64            `json:"confirmed"`
	Rejected          int64            `json:"rejected"`
	Unsettled         int64            `json:"unsettled"`
	Stats             *ReconStats      `json:"reliability"`
	Windows           []WindowStat     `json:"windows"`
	GeneratorValidity string           `json:"generatorValidity"`
	EventsDropped     int64            `json:"eventsDropped"`
	DedupOverflow     int64            `json:"dedupOverflow"`
	EvidenceErr       string           `json:"evidenceError,omitempty"` // 事件证据链失败原因（可追溯，R07-5）
	StopReason        string           `json:"stopReason"`
	Cleanup           CleanupResult    `json:"cleanupResult"`
	Outcome           string           `json:"outcome"`
	Violations        []string         `json:"violations"`
	OutcomeBeforeRejudge    string   `json:"outcomeBeforeRejudge,omitempty"`
	ViolationsBeforeRejudge []string `json:"violationsBeforeRejudge,omitempty"`
	RejudgeNote             string   `json:"rejudgeNote,omitempty"`
	SLO               SloThresholds    `json:"slo"`

	steadyMinPtr *int64 // finalize 前传递稳态最低在线
}

// PendingCount C2C 在途条数（清理核对用）。
func (c *WSClient) PendingCount() int {
	c.pendingMu.Lock()
	defer c.pendingMu.Unlock()
	return len(c.pending)
}

// GroupInFlight 群等待槽是否占用。
func (c *WSClient) GroupInFlight() bool {
	c.groupMu.Lock()
	defer c.groupMu.Unlock()
	return c.groupWait != nil
}

func writeFileForTest(path, content string) error {
	return os.WriteFile(path, []byte(content), 0o600)
}

// ctxStopReason 把 runCtx 结束原因映射为停止原因（R07-2：总时限与取消可区分）。
func ctxStopReason(ctx context.Context) string {
	if errors.Is(ctx.Err(), context.DeadlineExceeded) {
		return StopDeadline
	}
	return StopSigterm
}

// RunScenario 执行一轮。sigCh 关闭视为 SIGTERM 中止；调用者 ctx 取消或总时限
// （默认 600s，测试可经 prof.deadlineOverride 注入短限）到达同样中止（ABORTED）。
func RunScenario(ctx context.Context, prof *Profile, runID string, deps RunnerDeps, sigCh <-chan struct{}) (rep *RunReport, err error) {
	if prof == nil {
		return nil, fmt.Errorf("profile 为空")
	}
	// B 批：总时限来源优先级 = 测试注入 > profile maxRunSec > 硬上限 600s（实际时钟执行）
	deadline := prof.deadlineOverride
	if deadline <= 0 {
		if prof.MaxRunSec > 0 {
			deadline = time.Duration(prof.MaxRunSec) * time.Second
		} else {
			deadline = maxTotalRunSeconds * time.Second
		}
	}
	// R2-6：SIGTERM 桥接为取消源——慢登录/拨号/等待中的操作随 runCtx 及时中断
	//（不再只能等总时限）；watcher 由 runner 管理（runScenario 返回即退出）。
	// 调用者 ctx 仍为父级：取消来源 = 调用者 ctx / SIGTERM / 总时限，三者等效。
	sigCtx, sigCancel := context.WithCancel(ctx)
	defer sigCancel()
	if sigCh != nil {
		watchDone := make(chan struct{})
		defer close(watchDone)
		go func() {
			select {
			case <-sigCh:
				sigCancel()
			case <-watchDone:
			}
		}()
	}
	runCtx, runCancel := context.WithTimeout(sigCtx, deadline)
	defer runCancel()

	runDir := filepath.Join(prof.ResultsDir, runID)
	if err := os.MkdirAll(runDir, 0o755); err != nil {
		return nil, err
	}
	newLog := deps.MakeEventLog
	if newLog == nil {
		newLog = NewEventLog
	}
	el, err := newLog(filepath.Join(runDir, "events"), EventLogOptions{})
	if err != nil {
		return nil, err
	}
	sink := NewCollector(el, 1<<20)
	// ch08 批 E（G1）：公布实时状态，压测中即可经 /live 观测速率与积压
	SetLiveState(&LiveState{RunID: runID, StartedAt: time.Now(), Log: el, Col: sink})
	// G4：丢事件计数进 Prometheus——Grafana 运行中可见，>0 即 INCONCLUSIVE
	stopDroppedGauge := make(chan struct{})
	gaugeDone := make(chan struct{})
	go func() {
		defer close(gaugeDone)
		tick := time.NewTicker(time.Second)
		defer tick.Stop()
		StressEventsDropped.Set(0)
		for {
			select {
			case <-stopDroppedGauge:
				StressEventsDropped.Set(float64(el.Dropped()))
				return
			case <-tick.C:
				StressEventsDropped.Set(float64(el.Dropped()))
			}
		}
	}()
	rep = &RunReport{
		SchemaVersion: reportSchemaVersion, RunID: runID, ScenarioID: prof.ScenarioID,
		Calibration: prof.CalibrationRun, ClientModel: prof.ClientModel,
		Topology: prof.Target, PhaseTimes: map[string]int64{}, SLO: prof.SLO,
		StopReason: StopCompleted, Stats: &ReconStats{}, Cleanup: CleanupResult{PendingEmpty: true, GroupSlotsEmpty: true, TimersStopped: true},
	}
	writeSummary := deps.WriteSummary
	if writeSummary == nil {
		writeSummary = writeSummaryJSON
	}
	defer func() {
		// summary 写失败不得静默吞掉（R07-5）：并入返回错误，CLI 以非零退出呈现。
		if werr := writeSummary(runDir, rep); werr != nil {
			err = errors.Join(err, fmt.Errorf("summary.json 写入失败: %w", werr))
		}
	}()

	aborted := func() bool {
		select {
		case <-sigCh:
			return true
		case <-runCtx.Done():
			return true
		default:
			return false
		}
	}
	stopNow := func(reason string) { // 仅在 StopReason 仍为 completed 时记录首次原因
		if rep.StopReason == StopCompleted {
			rep.StopReason = reason
		}
	}
	nowPhase := func(name string) { rep.PhaseTimes[name] = time.Now().UnixMilli() }

	// ---- 阶段1：登录 + 建连爬坡（完成握手才计在线） ----
	// C1-10000：有界并发建连——最多 64 个在途账号，全局启动节奏 ≤ min(爬坡速率,50)/s；
	// 每账号恰一条连接（槽位数组，单写者），取消/失败路径不遗留 goroutine。
	nowPhase("ramp_start")
	accounts, err := LoadAccounts(prof.AccountsFile, prof.Connections)
	if err != nil {
		return rep, err
	}
	type liveConn struct {
		uid    int64
		token  string // T2：重连风暴复用（token 有效期内重拨不再登录）
		mu     sync.Mutex
		client *WSClient
		storm  bool // T2：风暴窗口内（已断未重连）——采样计为"在册"，真实掉线另行观测
	}

	startRate := prof.RampUpPerSec
	if startRate > maxRampStartsPerSec {
		startRate = maxRampStartsPerSec // 全局启动上限 50/s（受 profile 更低速率约束）
	}
	rampInterval := time.Second / time.Duration(startRate)
	slots := make([]*liveConn, prof.Connections) // 每槽单写者 → 无共享写竞争
	var loginFail, dialFail, loginAttempts atomic.Int64
	var workerStopped atomic.Bool // worker 因 ctx 取消提前退出（仅登记；stopReason 由主 goroutine 定）
	work := make(chan int)
	var wg sync.WaitGroup
	worker := func() {
		defer wg.Done()
		for i := range work {
			if runCtx.Err() != nil {
				workerStopped.Store(true)
				return
			}
			acct := accounts[i]
			loginAttempts.Add(1)
			// v21：登录重试 3 次（200ms 退避）——登录偶发超时（auth BCrypt 突发）会让 uid 缺席，
			// 配对奇数直接 ABORT 整轮；瞬时失败重试后自愈，不改变"真实登录"语义。
			var lr *LoginResult
			var lerr error
			for attempt := 0; attempt < 3; attempt++ {
				if attempt > 0 {
					select {
					case <-time.After(200 * time.Millisecond):
					case <-runCtx.Done():
					}
				}
				lr, lerr = deps.Login(runCtx, acct.Username, acct.Password)
				if lerr == nil {
					break
				}
				if runCtx.Err() != nil {
					break
				}
			}
			if lerr != nil {
				loginFail.Add(1)
				sink.Emit(Event{T: EvConn, TS: nowMs(), Recipient: uint64(i), Detail: "login_fail"})
				if runCtx.Err() != nil {
					// 取消/总时限经操作错误透出（R07-2）；停止原因由主 goroutine 统一判定
					workerStopped.Store(true)
					return
				}
				continue
			}
			sink.Emit(Event{T: EvConn, TS: nowMs(), Recipient: uint64(lr.UID), Detail: "login_ok"})
			client, derr := deps.Dial(runCtx, prof.Target, lr.UID, lr.Token)
			if derr != nil {
				dialFail.Add(1)
				sink.Emit(Event{T: EvConn, TS: nowMs(), Recipient: uint64(lr.UID), Detail: "handshake_fail"})
				if runCtx.Err() != nil {
					workerStopped.Store(true)
					return
				}
				continue
			}
			client.SetSink(sink)
			if prof.ReadRatio > 0 {
				client.SetReadPolicy(prof.ReadRatio, prof.ReadThrottleCount,
					time.Duration(prof.ReadThrottleMs)*time.Millisecond)
			}
			client.StartHeartbeat(prof.Heartbeat)
			sink.Emit(Event{T: EvConn, TS: nowMs(), Recipient: uint64(lr.UID), Detail: "handshake_ok"})
			slots[i] = &liveConn{uid: lr.UID, token: lr.Token, client: client}
		}
	}
	for w := 0; w < maxRampWorkers; w++ {
		wg.Add(1)
		go worker()
	}
	// 节拍器：主 goroutine 发启动票（保留 SIGTERM/ctx 的 stopNow 语义），可取消。
	for i := 0; i < prof.Connections; i++ {
		if aborted() {
			stopNow(ctxStopReason(runCtx))
			break
		}
		select {
		case work <- i:
		case <-sigCh:
			stopNow(StopSigterm)
		case <-runCtx.Done():
			stopNow(ctxStopReason(runCtx))
		}
		if rep.StopReason != StopCompleted {
			break
		}
		if i < prof.Connections-1 {
			timer := time.NewTimer(rampInterval)
			select {
			case <-timer.C:
			case <-sigCh:
				timer.Stop()
				stopNow(StopSigterm)
			case <-runCtx.Done():
				timer.Stop()
				stopNow(ctxStopReason(runCtx))
			}
			if rep.StopReason != StopCompleted {
				break
			}
		}
	}
	close(work)
	wg.Wait()
	if workerStopped.Load() && runCtx.Err() != nil {
		// worker 因取消/总时限提前退出：此处（主 goroutine 独占）统一确定停止原因
		stopNow(ctxStopReason(runCtx))
	}
	var conns []*liveConn
	for _, r := range slots {
		if r != nil {
			conns = append(conns, r)
		}
	}
	nowPhase("ramp_end")
	rep.Conn = ConnectionStats{
		LoginAttempts:       loginAttempts.Load(), // R2-3：实际调用次数（半途取消时不等于计划连接数）
		LoginOK:             int64(len(conns)) + dialFail.Load(),
		HandshakeAttempts:   int64(len(conns)) + dialFail.Load(),
		HandshakeOK:         int64(len(conns)),
		TargetOnline:        int64(prof.Connections),
		AbnormalDisconnects: 0,
	}

	cleanup := func() {
		nowPhase("cleanup_start")
		for _, lc := range conns {
			lc.client.Close()
		}
		abnormal := int64(0)
		for _, lc := range conns { // R2-3：异常断开来自实际关闭路径，非固定 0
			if lc.client.AbnormalClosed() {
				abnormal++
			}
		}
		rep.Conn.AbnormalDisconnects = abnormal
		pendingEmpty, slotsEmpty, closed := true, true, 0
		deadline := time.Now().Add(prof.CleanupTimeout)
		if dl, ok := runCtx.Deadline(); ok && dl.Before(deadline) {
			deadline = dl // R2-6：总时限剩余钳制——不跨上限再等一轮完整清理
		}
		for { // 至少核对一次（总时限已过时也要如实报告当前状态）
			pendingEmpty, slotsEmpty, closed = true, true, 0
			for _, lc := range conns {
				if lc.client.PendingCount() > 0 {
					pendingEmpty = false
				}
				if lc.client.GroupInFlight() {
					slotsEmpty = false
				}
				select {
				case <-lc.client.Done():
					closed++
				default:
				}
			}
			if pendingEmpty && slotsEmpty && closed == len(conns) {
				break
			}
			if !time.Now().Before(deadline) || runCtx.Err() != nil {
				break // 清理时限/总时限到达：不再等待，如实报告
			}
			time.Sleep(50 * time.Millisecond)
		}
		timersStopped := true
		for _, lc := range conns { // R3：清理证明包含定时器（不只查在途表/群槽/Done）
			if lc.client.UnstoppedWaitTimers() != 0 {
				timersStopped = false
			}
		}
		nowPhase("cleanup_end")
		rep.Cleanup = CleanupResult{
			PendingEmpty: pendingEmpty, GroupSlotsEmpty: slotsEmpty,
			TimersStopped:     timersStopped,
			ConnectionsClosed: closed,
		}
	}

	// finalize 收尾：清理 → 事件证据链闭合（关闭/回放）→ 对账 → 判定。
	// 证据链损坏（R07-5）优先级：ABORTED > INCONCLUSIVE，绝不 PASS。
	finalize := func(model DeliveryModel) {
		cleanup()
		close(stopDroppedGauge)
		<-gaugeDone
		closeErr := sink.Close() // 停写入并 flush 全部分片；错误=证据不完整
		rep.EventsDropped = sink.Dropped()
		rep.DedupOverflow = sink.DedupOverflow()
		rep.GeneratorValidity = "na"

		var stats *ReconStats
		var replayErr error
		if closeErr == nil {
			replay := ReplayEvents
			if deps.ReplayEvents != nil {
				replay = deps.ReplayEvents
			}
			// v61：流式对账（ReconcileSource 逐条消费，不物化事件切片）——15000/s×600s≈9M 事件
			// 切片物化(~3-4GB)叠加运行期工作集曾三连 OOM 于本收尾阶段（v57-v59）。
			src := EventSource(func(yield func(Event) error) error {
				return replay(el.Dir(), yield)
			})
			stats, replayErr = ReconcileStream(src, model, ReconOptions{
				MaxEvents:          prof.MaxReplayEvents,
				SteadyStartMs:      rep.PhaseTimes["steady_start"],
				SteadyEndMs:        rep.PhaseTimes["steady_end"],
				DeliveryDeadlineMs: rep.PhaseTimes["steady_end"] + prof.Drain.Milliseconds(),
			})
		}
		if closeErr != nil || replayErr != nil {
			var v []string
			if rep.StopReason != StopCompleted {
				v = append(v, "aborted:"+rep.StopReason)
			}
			if closeErr != nil {
				v = append(v, "events_io_error")
				rep.EvidenceErr = "事件日志关闭/flush 失败: " + closeErr.Error()
			}
			if replayErr != nil {
				if errors.Is(replayErr, ErrBudgetExceeded) {
					v = append(v, "replay_budget_exceeded")
				} else {
					v = append(v, "events_replay_corrupt")
				}
				if rep.EvidenceErr != "" {
					rep.EvidenceErr += "; "
				}
				rep.EvidenceErr += "事件回放失败: " + replayErr.Error()
			}
			rep.Outcome = OutcomeInconclusive
			if rep.StopReason != StopCompleted {
				rep.Outcome = OutcomeAborted
			}
			rep.Violations = v
			rep.Stats = &ReconStats{}
			return
		}
		if replayErr != nil {
			rep.Outcome = OutcomeInconclusive
			if rep.StopReason != StopCompleted {
				rep.Outcome = OutcomeAborted
			}
			rep.Violations = []string{"replay_budget_exceeded"}
			rep.EvidenceErr = "对账预算超限: " + replayErr.Error()
			rep.Stats = &ReconStats{}
			return
		}
		rep.Stats = stats
		rep.Scheduled, rep.Started, rep.WireWritten = stats.Scheduled, stats.Started, stats.WireWritten
		rep.NotStarted, rep.Confirmed, rep.Rejected, rep.Unsettled = stats.NotStarted, stats.Confirmed, stats.Rejected, stats.Unsettled
		rep.Windows = stats.Windows
		if prof.ScenarioID != "c1" {
			rep.GeneratorValidity = "valid"
			if float64(stats.SteadyStarted) < float64(stats.SteadyScheduled)*0.99 {
				rep.GeneratorValidity = "invalid"
			}
		}
		cleanupOK := rep.Cleanup.PendingEmpty && rep.Cleanup.GroupSlotsEmpty && rep.Cleanup.TimersStopped &&
			rep.Cleanup.ConnectionsClosed == len(conns)
		if rep.steadyMinPtr != nil {
			rep.Conn.SteadyMinOnline = *rep.steadyMinPtr
		}
		oc, v := JudgeOutcome(JudgeInput{
			Scenario: prof.ScenarioID, StopReason: rep.StopReason, Stats: stats,
			Conn: rep.Conn, SLO: prof.SLO,
			// v16：DedupOverflow 不再并入证据完整性——在线去重只是预筛，溢出后每条
			// EvPush 仍带原始 Dup 语义完整落盘，权威判重由事件回放精确重算
			//（raw_dup_rate 门禁照常生效）。此前 5K msg/s×330s≈180 万唯一键 > 1M 缓存，
			// 60 万次溢出被误判为 INCONCLUSIVE。
			EventsDropped: rep.EventsDropped,
			CleanupOK:     cleanupOK, Model: model,
		})
		rep.Outcome, rep.Violations = oc, v
	}

	// 中止于建连阶段
	if rep.StopReason != StopCompleted || len(conns) == 0 {
		if rep.StopReason == StopCompleted {
			rep.StopReason = StopError
		}
		finalize(DeliveryModel{Kind: prof.ScenarioID})
		return rep, nil
	}

	// ---- 模型装配 ----
	var model DeliveryModel
	var senderConns []*WSClient
	var c2cPeers []int64
	var senderUIDs []uint64 // g1：发送者 uid（与 senderConns/senderGroup 平行）
	var senderGroup []int64 // T3 多群：senderIdx → groupId
	switch prof.ScenarioID {
	case "c1":
		model = DeliveryModel{Kind: "c1"}
	case "m1":
		sorted := append([]*liveConn(nil), conns...)
		sort.Slice(sorted, func(i, j int) bool { return sorted[i].uid < sorted[j].uid })
		uids := make([]int64, len(sorted))
		for i, lc := range sorted {
			uids[i] = lc.uid
		}
		pairs, perr := PairAdjacent(uids)
		if perr != nil {
			rep.StopReason = StopError
			finalize(DeliveryModel{Kind: "c2c"})
			err = fmt.Errorf("配对失败: %w", perr)
			return rep, err
		}
		peerOf := map[int64]int64{}
		for _, pr := range pairs {
			peerOf[pr[0]] = pr[1]
			peerOf[pr[1]] = pr[0]
		}
		senderUIDs := make([]uint64, len(sorted))
		for i, lc := range sorted {
			senderConns = append(senderConns, lc.client)
			c2cPeers = append(c2cPeers, peerOf[lc.uid])
			senderUIDs[i] = uint64(lc.uid)
		}
		peers := map[int]uint64{}
		for i := range sorted {
			peers[i] = uint64(peerOf[sorted[i].uid])
		}
		model = DeliveryModel{Kind: "c2c", SenderUIDs: senderUIDs, C2CPeer: peers}
	case "g1":
		byUID := map[int64]*WSClient{}
		for _, lc := range conns {
			byUID[lc.uid] = lc.client
		}
		allMembers := make([]uint64, 0, len(prof.GroupMembers()))
		senderGroup = []int64{} // T3 多群（赋值外层变量；勿用 := 遮蔽）
		for _, spec := range prof.GroupSpecs() {
			allMembers = append(allMembers, spec.Members...)
			picked := 0
			for _, m := range spec.Members { // 每群排序后前 groupSenders 个且在线
				if picked >= prof.GroupSenders {
					break
				}
				if c, ok := byUID[int64(m)]; ok {
					senderConns = append(senderConns, c)
					senderUIDs = append(senderUIDs, m)
					senderGroup = append(senderGroup, spec.GroupID)
					picked++
				}
			}
		}
		model = DeliveryModel{Kind: "group", SenderUIDs: senderUIDs, GroupMembers: allMembers, GroupRecipients: groupRecipientsOf(prof.GroupSpecs(), senderUIDs)}
	}
	// ---- 阶段2：负载（预热+稳态） ----
	var plan []PlannedSend
	if prof.MessageRatePerSec > 0 && len(senderConns) > 0 {
		plan, err = BuildRatePlanBounded(prof.Warmup, prof.Steady, prof.MessageRatePerSec, len(senderConns), prof.MaxPlanEntries)
		if err != nil {
			rep.StopReason = StopError
			finalize(model)
			return rep, err
		}
	}
	loadStart := time.Now()
	rep.PhaseTimes["load_start"] = loadStart.UnixMilli()
	dispCfg := DispatcherConfig{
		StartTime: loadStart,
		Plan:      plan, AckTimeout: prof.AckTimeout, ContentSize: prof.MessageSizeBytes,
		RunID: runID, C2CPeers: c2cPeers,
		PerConnInflight:   prof.C2CPerConnInflight,
		GlobalInflightMax: minInt(32768, prof.C2CPerConnInflight*maxInt(1, len(senderConns))),
	}
	if prof.ScenarioID == "g1" {
		dispCfg.GroupSenderGroup = senderGroup
		sink.Emit(Event{T: EvPhase, TS: nowMs(),
			Detail: "dispatch_mode groupId=" + fmt.Sprint(prof.GroupID) +
				" senderGroup=" + fmt.Sprint(len(dispCfg.GroupSenderGroup)) +
				" specs=" + fmt.Sprint(len(prof.GroupSpecs())) +
				" senders=" + fmt.Sprint(len(senderConns))})
		dispCfg.GroupID = prof.GroupID // 单群兼容（多群时为 0，由 SenderGroup 决定）
		dispCfg.PerConnInflight = prof.C2CPerConnInflight // ch08 S2：可配（≥1）；缺省 1
		dispCfg.GlobalInflightMax = minInt(32768, len(senderConns))
	}
	// R3：调度取消接通运行上下文——SIGTERM/调用者取消/总时限随 runCtx 停止新发压
	//（停止后 dispatcher.Run 在计划等待与逐条派发前都检查 ctx，不漏出迟到写）。
	loadCtx, loadCancel := context.WithCancel(runCtx)
	defer loadCancel()
	dispatcher := NewDispatcher(dispCfg, sink, senderConns)
	dispDone := make(chan struct{})
	go func() {
		defer close(dispDone)
		if derr := dispatcher.Run(loadCtx); derr != nil && !errors.Is(derr, context.Canceled) &&
			!errors.Is(derr, context.DeadlineExceeded) { // deadline 是预期停止路径，非调度器异常
			log.Printf("调度器异常退出: %v", derr)
		}
	}()

	// 窗口监控：200ms 采样在线量（稳态内记录最低在线）；每 10s 写窗口行。
	// R07-1：阶段时钟主导——warmup+steady 必须真实走满；调度器结束（含空计划）
	// 只置空 dispDoneCh，稳态监测与阶段推进继续，直至 steadyEndAt 或中止。
	steadyStartAt := loadStart.Add(prof.Warmup)
	steadyEndAt := steadyStartAt.Add(prof.Steady)
	ticker := time.NewTicker(200 * time.Millisecond)
	defer ticker.Stop()
	phaseClock := time.NewTimer(time.Until(steadyEndAt))
	defer phaseClock.Stop()
	var steadyMin = int64(len(conns))
	stormMin := int64(len(conns)) // T2：风暴窗真实在线最低值（风暴槽不计入损失）
	winStart := loadStart
	prevSched, prevStarted := int64(0), int64(0)
	steadyDone := false
	dispDoneCh := dispDone
	sample := func(now time.Time) {
		online := int64(0)   // 当前真实在线（当前 client 存活）
		storming := int64(0) // 剧本内断开、重连中（不计损失，单独观测）
		for _, lc := range conns {
			lc.mu.Lock()
			st := lc.storm
			cl := lc.client
			lc.mu.Unlock()
			select {
			case <-cl.Done():
			default:
				online++
			}
			if st {
				storming++
			}
		}
		registry := online + storming // 在册在线：风暴槽视为"还在系统里"
		if now.After(steadyStartAt) && now.Before(steadyEndAt) {
			if registry < steadyMin {
				steadyMin = registry
			}
			if online < stormMin {
				stormMin = online
			}
		}
		if now.Sub(winStart) >= windowInterval {
			// R2-3：窗口两字段同为窗口差值（旧实现 Started 累计→第二窗显示 100/200）
			appendWindowJSONL(runDir, WindowStat{
				StartMs:   winStart.UnixMilli(),
				Scheduled: sink.Get(EvSched) - prevSched,
				Started:   sink.Get(EvStart) - prevStarted,
			}, online)
			prevSched = sink.Get(EvSched)
			prevStarted = sink.Get(EvStart)
			winStart = now
		}
	}
	// T2 重连风暴：稳态内 stormStartSec 时刻按 stormRatio 断开（错峰 spread），
	// 各槽随机延迟后重拨原槽位（复用 token；发送者槽排除——避免派发槽位失效）。
	// 断开走本地 Close（closed_normal），不计异常断线；采样把风暴槽计为"在册"。
	var stormDown, stormUp, stormLastRecover, stormDialFail atomic.Int64
	// ch08 S5（v2）：重连并发闸（防发压机侧 50K 并发拨号自伤；实测 10K 规模无闸可过、
	// 100K 规模需有界——被测侧 nginx/connect 接受的突发有上限）
	stormSem := make(chan struct{}, 300)
	stormEnabled := prof.StormRatio > 0
	stormNotRecovered := false
	var stormDownN, stormUpN int64
	if stormEnabled {
		senderSet := map[uint64]bool{}
		for _, uid := range senderUIDs {
			senderSet[uid] = true
		}
		rng := rand.New(rand.NewSource(prof.RandomSeed))
		idxs := rng.Perm(len(conns))
		k := len(conns) * prof.StormRatio / 100
		chosen := make([]*liveConn, 0, k)
		for _, i := range idxs {
			if len(chosen) >= k {
				break
			}
			lc := conns[i]
			if senderSet[uint64(lc.uid)] {
				continue // 发送者不参与风暴（保持派发槽位有效）
			}
			chosen = append(chosen, lc)
		}
		spread := time.Duration(prof.StormSpreadMs) * time.Millisecond / time.Duration(maxInt(1, len(chosen)))
		jitter := time.Duration(prof.StormReconnectJitterMs) * time.Millisecond
		sink.Emit(Event{T: EvPhase, TS: nowMs(), Detail: "storm_scheduled",
			Conn: fmt.Sprintf("ratio=%d%% targets=%d", prof.StormRatio, len(chosen))})
		go func() {
			time.Sleep(time.Until(steadyStartAt.Add(time.Duration(prof.StormStartSec) * time.Second)))
			var swg sync.WaitGroup
			for i, lc := range chosen {
				swg.Add(1)
				go func(lc *liveConn, delay time.Duration, jSeed int64) {
					defer swg.Done()
					time.Sleep(delay)
					jr := rand.New(rand.NewSource(jSeed))
					lc.mu.Lock()
					lc.storm = true
					old := lc.client
					lc.mu.Unlock()
					old.Close()
					stormDown.Add(1)
					sink.Emit(Event{T: EvConn, TS: nowMs(), Recipient: uint64(lc.uid), Detail: "storm_down"})
					time.Sleep(time.Duration(jr.Int63n(int64(jitter) + 1)))
					// ch08 S5（v2）：有界并发 + 退避重试——原单次拨号在 50K 突发下
					// 失败即永久放弃（1,279/50,000）。并发闸防发压机侧 socket 风暴，
					// 重试吸收被测侧瞬时拒绝（60s 恢复窗内 3 次退避足够）。
					var nc *WSClient
					var derr error
					for attempt := 1; attempt <= 3; attempt++ {
						stormSem <- struct{}{}
						nc, derr = deps.Dial(runCtx, prof.Target, lc.uid, lc.token)
						<-stormSem
						if derr == nil {
							break
						}
						stormDialFail.Add(1)
						sink.Emit(Event{T: EvConn, TS: nowMs(), Recipient: uint64(lc.uid),
							Detail: "storm_reconnect_fail",
							Reason: fmt.Sprintf("attempt=%d: %s", attempt, derr.Error())})
						if attempt < 3 {
							time.Sleep(time.Duration(attempt) * 400 * time.Millisecond)
						}
					}
					if derr != nil {
						return // 保持 storm=true：未恢复，判定按 storm_not_recovered
					}
					nc.SetSink(sink)
					if prof.ReadRatio > 0 {
						nc.SetReadPolicy(prof.ReadRatio, prof.ReadThrottleCount,
							time.Duration(prof.ReadThrottleMs)*time.Millisecond)
					}
					nc.StartHeartbeat(prof.Heartbeat)
					lc.mu.Lock()
					lc.client = nc
					lc.storm = false
					lc.mu.Unlock()
					stormUp.Add(1)
					stormLastRecover.Store(nowMs())
					sink.Emit(Event{T: EvConn, TS: nowMs(), Recipient: uint64(lc.uid), Detail: "storm_reconnected"})
				}(lc, time.Duration(i)*spread, prof.RandomSeed+int64(i))
			}
			swg.Wait()
		}()
	}

monitor:
	for !steadyDone {
		select {
		case <-dispDoneCh:
			dispDoneCh = nil // 调度结束不替代阶段时钟（R07-1）
		case <-sigCh:
			rep.StopReason = StopSigterm
			break monitor
		case <-runCtx.Done():
			rep.StopReason = ctxStopReason(runCtx)
			break monitor
		case now := <-ticker.C:
			sample(now)
		case <-phaseClock.C:
			steadyDone = true // warmup+steady 阶段时钟走完（R07-1）
		}
	}
	// 取消贯穿写闸门与底层写；确认 dispatcher 退出后才发布 load_end，避免迟到写。
	loadCancel()
	<-dispDone
	nowPhase("load_end")
	rep.PhaseTimes["steady_start"] = steadyStartAt.UnixMilli()
	rep.PhaseTimes["steady_end"] = steadyEndAt.UnixMilli()

	// T2：风暴收尾等待（有界）——重连预算内未恢复的记违规
	if stormEnabled {
		budget := time.Duration(prof.StormRecoverySec)*time.Second + time.Duration(prof.StormSpreadMs)*time.Millisecond
		deadline := time.Now().Add(budget)
		for time.Now().Before(deadline) && stormUp.Load() < stormDown.Load() && runCtx.Err() == nil {
			time.Sleep(100 * time.Millisecond)
		}
		sd, su := stormDown.Load(), stormUp.Load()
		rep.Conn.StormDisconnects = sd
		rep.Conn.StormReconnects = su
		if lr := stormLastRecover.Load(); lr > 0 {
			rep.Conn.StormRecoverMs = lr - steadyStartAt.UnixMilli()
		}
		rep.Conn.StormMinOnline = stormMin
		// ch08 S5 修复：违规标记延后到 finalize 之后应用（finalize 会整体覆盖 outcome/violations）
		stormNotRecovered = sd > 0 && su < sd
		stormDownN, stormUpN = sd, su
		nowPhase("storm_end")
	}

	// ---- 阶段3：收尾（停发，保留接收/ACK） ----
	nowPhase("drain_start")
	drain := prof.Drain
	if rep.StopReason != StopCompleted && drain > 10*time.Second {
		drain = 10 * time.Second // 中止时有界收尾
	}
	drainTimer := time.NewTimer(drain)
	defer drainTimer.Stop()
drainWait:
	for {
		select {
		case <-drainTimer.C:
			break drainWait
		case <-sigCh:
			if rep.StopReason == StopCompleted {
				rep.StopReason = StopSigterm
			}
			break drainWait
		case <-runCtx.Done():
			stopNow(ctxStopReason(runCtx))
			break drainWait
		}
	}
	nowPhase("drain_end")

	// v60：负载结束即释放发送计划/派发器引用并归还物理内存——15000/s 全程计划表(~2GB)
	// 常驻到函数返回，叠加 finalize 回放的全量事件载入(~3GB)曾三连 OOM 于 cleanup/replay
	//（v57-v59 "runtime: out of memory"，退出的都是已排空后的收尾阶段）。计划此刻已消费完毕。
	dispCfg.Plan = nil
	plan = nil
	dispatcher = nil
	runtime.GC()
	debug.FreeOSMemory()

	// ---- 阶段4：清理 + 对账 + 判定 ----
	rep.steadyMinPtr = &steadyMin
	finalize(model)

	// ch08 S5：风暴恢复门禁在 finalize 之后应用（finalize 内部整体覆盖判定字段）；
	// main 侧返回后会重写 summary，故此处变更可持久化。
	if stormEnabled {
		rep.Conn.StormDialFail = stormDialFail.Load()
		if stormNotRecovered {
			if rep.Outcome == OutcomePass {
				rep.Outcome = OutcomeFail
			}
			rep.Violations = append(rep.Violations,
				fmt.Sprintf("storm_not_recovered(%d/%d)", stormUpN, stormDownN))
		}
	}
	return rep, nil
}

// windowInterval 在线窗口统计间隔（10s；测试可缩短以验证多窗口径，R2-3）。
var windowInterval = 10 * time.Second

// groupRecipientsOf T3：按 senderUIDs 顺序解析每发送者的群预期接收集（含发送者回显）。
// 发送者 uid 不在任何群（不可能：发送者取自群成员）时回退全体成员。
func groupRecipientsOf(specs []GroupSpec, senderUIDs []uint64) [][]uint64 {
	out := make([][]uint64, len(senderUIDs))
	uidGroup := map[uint64][]uint64{}
	for _, spec := range specs {
		for _, m := range spec.Members {
			uidGroup[m] = spec.Members
		}
	}
	for i, uid := range senderUIDs {
		if members, ok := uidGroup[uid]; ok {
			out[i] = members
		}
	}
	return out
}

func minInt(a, b int) int {
	if a < b {
		return a
	}
	return b
}

func maxInt(a, b int) int {
	if a > b {
		return a
	}
	return b
}

func appendWindowJSONL(runDir string, w WindowStat, online int64) {
	path := filepath.Join(runDir, "windows.jsonl")
	f, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o644)
	if err != nil {
		return
	}
	defer f.Close()
	line, _ := json.Marshal(map[string]int64{
		"startMs": w.StartMs, "scheduled": w.Scheduled, "started": w.Started, "online": online,
	})
	_, _ = f.Write(append(line, '\n'))
}

// WriteRunReport 把报告写入 <runDir>/summary.json（main 在补充 profileHash 后重写用）。
func WriteRunReport(runDir string, rep *RunReport) error { return writeSummaryJSON(runDir, rep) }

func writeSummaryJSON(runDir string, rep *RunReport) error {
	data, err := json.MarshalIndent(rep, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(filepath.Join(runDir, "summary.json"), data, 0o644)
}
