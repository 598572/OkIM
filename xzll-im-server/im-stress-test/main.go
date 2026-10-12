package main

import (
	"encoding/json"
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"

	"im-stress-test/internal"
)

// 冒烟阶段安全参数（与服务端读空闲阈值 30s 对应）
const maxHeartbeat = 30 * time.Second

func main() {
	os.Exit(run(os.Args[1:]))
}

// run CLI 入口（可测试）：返回进程退出码。
// R07-3：-preflight 必须搭配 -profile——无 profile 的预检没有输入对象，
// 在任何登录/WS/账号读取之前显式拒绝，不得落入旧场景路径。
func run(args []string) int {
	fs := flag.NewFlagSet("im-stress-test", flag.ContinueOnError)
	scenario := fs.String("scenario", "c2c", "压测场景: connection / c2c / group / mixed")
	targets := fs.String("targets", "", "im-connect 地址，多个逗号分隔（白名单：192.168.1.131:10001 / 192.168.1.132:10001 / 192.168.1.200:10001 或 192.168.1.101:8090）")
	connections := fs.Int("connections", 0, "总连接数（当前环境硬上限 100）")
	rampUp := fs.Int("ramp-up", 3, "每秒新增连接数（冒烟要求整体爬坡 ≥30s）")
	rate := fs.Int("rate", 1000, "消息速率 (msg/s)（全局速率模式；-msg-interval 优先）")
	duration := fs.Duration("duration", 5*time.Minute, "压测持续时间（冒烟每轮 ≤10m）")
	metricsAddr := fs.String("metrics-addr", ":19000", "Prometheus 指标监听地址")
	content := fs.String("content", "", "消息内容（空=使用默认）")

	// 契约版新参数：真实登录 + 冒烟语义
	accountsCSV := fs.String("accounts-csv", "", "仓库外账号文件 username,password（权限 600，必填）")
	authBase := fs.String("auth-base", "http://192.168.1.101:8090", "登录入口（白名单校验）")
	deviceType := fs.String("device-type", "1", "登录 device_type（1=android 2=ios 3=小程序 4=web）")
	msgInterval := fs.Duration("msg-interval", 0, "每用户发消息间隔（如 5s；>0 时 c2c 走冒烟模式=固定配对，=0 走全局速率）")
	ackTimeout := fs.Duration("ack-timeout", 10*time.Second, "服务端 ACK 等待超时")
	heartbeat := fs.Duration("heartbeat", 25*time.Second, "心跳间隔（WS Ping，必须 <30s）")
	runID := fs.String("run-id", "", "唯一 runId（空=自动生成：时间戳+场景+连接数）")
	rejudgePath := fs.String("rejudge", "", "重判模式：读取 summary.json 路径，按场景感知门禁重算 outcome/violations（原始指标字段不变）")
	resultsDir := fs.String("results-dir", "runs", "结果目录根（本轮报告写入 <results-dir>/<runId>/）")

	// 兼容旧参数（真实登录模式下 uid 来自 JWT，不再使用）
	baseUID := fs.Int64("base-uid", 0, "（已废弃）起始 userId——真实登录模式下忽略")
	machineID := fs.Int64("machine-id", 0, "（已废弃）雪花 machineID——真实登录模式下忽略")

	// profile 统一入口（08 §6）：--preflight 只校验；正式运行走 profile 全量配置
	profilePath := fs.String("profile", "", "profile 文件路径（properties；统一单轮入口）")
	preflightOnly := fs.Bool("preflight", false, "只做预检（校验配置/账号/预算，不登录不建连）")
	if err := fs.Parse(args); err != nil {
		return exitConfigError
	}
	_ = baseUID
	_ = machineID

	// R07-3：preflight 是只读预检，输入对象只能是 profile；无 profile 时在
	// 任何登录/建连/账号读取前拒绝（即使携带了旧场景参数也不得进入旧路径）。
	if *preflightOnly {
		if *profilePath == "" {
			fmt.Println("拒绝：-preflight 只做只读预检，必须搭配 -profile 指明预检对象；")
			fmt.Println("未提供 profile 的 -preflight 没有预检输入，不得进入场景运行（不登录、不建连、不读账号）。")
			return exitConfigError
		}
		return runProfileMode(*profilePath, true, *runID, *deviceType, *metricsAddr)
	}
	if *rejudgePath != "" {
		return runRejudge(*rejudgePath)
	}
	if *profilePath != "" {
		return runProfileMode(*profilePath, false, *runID, *deviceType, *metricsAddr)
	}

	if *connections == 0 || *targets == "" || *accountsCSV == "" {
		fmt.Println("必填参数缺失。用法示例（冒烟）：")
		fmt.Println("  ./im-stress-test -scenario=c2c -targets=192.168.1.131:10001 -connections=1 \\")
		fmt.Println("      -ramp-up=1 -msg-interval=5s -duration=2m -accounts-csv=/path/accounts.csv")
		fmt.Println("目标白名单：192.168.1.131:10001 / 192.168.1.132:10001 / 192.168.1.200:10001（单机直连）/ 192.168.1.101:8090（三节点 Nginx）")
		return exitConfigError
	}

	targetList := strings.Split(*targets, ",")

	// 安全策略：目标白名单 / 连接数上限 / 登录入口白名单（违规直接退出）
	if err := internal.ValidatePolicy(targetList, *connections, *authBase); err != nil {
		log.Fatalf("拒绝运行: %v", err)
	}
	if *heartbeat >= maxHeartbeat {
		log.Fatalf("拒绝运行: 心跳间隔 %v 必须 < %v（服务端读空闲阈值）", *heartbeat, maxHeartbeat)
	}
	if *msgInterval > 0 && *msgInterval < 5*time.Second {
		log.Printf("[WARN] -msg-interval=%v < 5s，冒烟要求消息间隔不低于 5s", *msgInterval)
	}

	autoRunID := fmt.Sprintf("%s-%s-u%d", time.Now().Format("20060102-150405"), *scenario, *connections)
	if *runID == "" {
		*runID = autoRunID
	}

	config := &internal.Config{
		Scenario:    *scenario,
		Targets:     targetList,
		Connections: *connections,
		RampUp:      *rampUp,
		Rate:        *rate,
		Duration:    *duration,
		BaseUID:     *baseUID,
		MachineID:   *machineID,
		MetricsAddr: *metricsAddr,
		Heartbeat:   *heartbeat,
		Content:     *content,
		AccountsCSV: *accountsCSV,
		AuthBase:    *authBase,
		DeviceType:  *deviceType,
		MsgInterval: *msgInterval,
		AckTimeout:  *ackTimeout,
		RunID:       *runID,
		ResultsDir:  *resultsDir,
	}

	// 结果目录 + 日志双写（stdout + runs/<runId>/run.log）
	runDir := filepath.Join(*resultsDir, *runID)
	if err := os.MkdirAll(runDir, 0o755); err != nil {
		log.Fatalf("创建结果目录失败 %s: %v", runDir, err)
	}
	logFile, err := os.OpenFile(filepath.Join(runDir, "run.log"), os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o644)
	if err != nil {
		log.Fatalf("打开日志文件失败: %v", err)
	}
	defer logFile.Close()
	log.SetOutput(io.MultiWriter(os.Stdout, logFile))

	fmt.Println("=== XZLL-IM 压测工具（真实登录契约版）===")
	fmt.Printf("runId:     %s\n", config.RunID)
	fmt.Printf("场景:      %s\n", config.Scenario)
	fmt.Printf("目标:      %v\n", config.Targets)
	fmt.Printf("登录入口:  %s\n", config.AuthBase)
	fmt.Printf("连接数:    %d（每连接一个独立账号）\n", config.Connections)
	fmt.Printf("Ramp-up:   %d/s\n", config.RampUp)
	if config.MsgInterval > 0 {
		fmt.Printf("消息模式:  冒烟（固定配对，每用户间隔 %v）\n", config.MsgInterval)
	} else {
		fmt.Printf("消息模式:  全局速率 %d msg/s\n", config.Rate)
	}
	fmt.Printf("持续时间:  %v\n", config.Duration)
	fmt.Printf("心跳:      %v（WS Ping）\n", config.Heartbeat)
	fmt.Printf("ACK超时:   %v\n", config.AckTimeout)
	fmt.Printf("指标地址:  %s\n", config.MetricsAddr)
	fmt.Printf("结果目录:  %s\n", runDir)
	fmt.Println("==========================================")

	// 启动 Prometheus 指标服务
	internal.StartMetricsServer(config.MetricsAddr)

	// 信号处理（Ctrl+C 优雅退出，写 summary）
	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM)
	go func() {
		<-sigCh
		log.Println("收到中断信号，正在退出...")
		internal.WriteSummary(runDir)
		os.Exit(0)
	}()

	// 运行场景
	s, err := internal.GetScenario(config.Scenario)
	if err != nil {
		log.Fatalf("错误: %v", err)
	}
	log.Printf("场景: %s", s.Name())

	runErr := s.Run(config)

	// 收尾：写 summary（指标快照）
	internal.WriteSummary(runDir)
	if runErr != nil {
		log.Fatalf("压测失败: %v", runErr)
	}
	return exitOK
}

// 退出码约定（profile 模式；报告 outcome 与退出码独立呈现）：
// 0=完成且 PASS；1=配置/输入错误；2=保护策略拒绝；3=SIGTERM 中止；4=完成但非 PASS。
const (
	exitOK          = 0
	exitConfigError = 1
	exitPolicy      = 2
	exitAborted     = 3
	exitNonPass     = 4
)

// runProfileMode profile 统一入口：preflight 只校验；运行走 RunScenario 全生命周期。
// B 批：正式运行在任何登录/WS 之前启动 /metrics（同步绑定失败即非零退出；
// 本地 ServeMux 有界关闭，各退出路径回收端口）；maxRunSec 经实际时钟执行总时限。
func runProfileMode(profilePath string, preflightOnly bool, runID, deviceType, metricsAddr string) int {
	return runProfileModeWithDeps(profilePath, preflightOnly, runID, deviceType, metricsAddr, nil)
}

// runProfileModeWithDeps 可注入 RunnerDeps（测试用）；deps 为 nil 时使用真实登录/建连。
func runProfileModeWithDeps(profilePath string, preflightOnly bool, runID, deviceType, metricsAddr string, deps *internal.RunnerDeps) int {
	prof, err := internal.LoadProfile(profilePath)
	if err != nil {
		fmt.Printf("profile 加载失败: %v\n", err)
		var pv *internal.PolicyViolationError
		// 保护策略拒绝（exit 2）：白名单/连接上限/计划与回放预算上限（R07-4）
		if errors.As(err, &pv) || strings.Contains(err.Error(), "白名单") ||
			strings.Contains(err.Error(), "上限") || strings.Contains(err.Error(), "预算") {
			return exitPolicy
		}
		return exitConfigError
	}
	// ch08 十万连接：多源 IP 注入（拨号轮询绑定）
	internal.SetSourceIPs(prof.SourceIPs)

	hash, _ := internal.ProfileHash(profilePath)
	fmt.Println("=== im-stress-test profile 模式 ===")
	if preflightOnly {
		res := internal.Preflight(prof)
		for _, line := range res.Lines {
			fmt.Println("  " + line)
		}
		if res.Err != nil {
			fmt.Printf("preflight 拒绝: %v\n", res.Err)
			return exitPolicy
		}
		fmt.Println("preflight 通过（未登录、未建连、未修改环境、未监听）")
		return exitOK
	}
	// B 批：profile 的 metricsAddr 优先，未配置回落 CLI -metrics-addr（默认 :19000）
	listenAddr := prof.MetricsAddr
	if listenAddr == "" || listenAddr == ":19000" && metricsAddr != "" && metricsAddr != ":19000" {
		listenAddr = metricsAddr
	}
	stopMetrics, merr := internal.StartProfileMetrics(listenAddr)
	if merr != nil {
		fmt.Printf("指标监听启动失败: %v\n", merr)
		return exitConfigError
	}
	defer func() { _ = stopMetrics() }() // 正常/失败/取消路径均回收端口
	// B 批：maxRunSec 即本轮实际总时限（RunScenario 内部以实际时钟执行，含登录/建连/收尾）
	if runID == "" {
		runID = fmt.Sprintf("%s-%s-c%d-p%d", time.Now().Format("20060102-150405"), prof.ScenarioID, prof.Connections, os.Getpid())
	}
	fmt.Printf("runId=%s scenario=%s profileHash=%s\n", runID, prof.ScenarioID, hash)

	// 先接收停止信号，再公布身份文件，避免文件已可见时 SIGTERM 仍走默认退出。
	sigNotify := make(chan os.Signal, 1)
	signal.Notify(sigNotify, syscall.SIGINT, syscall.SIGTERM)
	defer signal.Stop(sigNotify)
	runDir, err := createRunIdentity(prof.ResultsDir, runID)
	if err != nil {
		fmt.Printf("运行身份创建失败: %v\n", err)
		return exitConfigError
	}
	defer os.Remove(filepath.Join(runDir, "pressure.pid"))

	sigCh := make(chan struct{}, 1)
	watchDone := make(chan struct{})
	defer close(watchDone)
	go func() {
		select {
		case <-sigNotify:
			fmt.Println("收到停止信号，进入有界收尾…")
			close(sigCh)
		case <-watchDone:
		}
	}()

	depsValue := internal.DefaultDeps(prof.AuthBase, deviceType)
	if deps != nil {
		depsValue = *deps
	}
	rep, err := internal.RunScenario(context.Background(), prof, runID, depsValue, sigCh)
	if rep != nil {
		rep.ProfileHash = hash
		// summary 重写失败不得静默吞掉（R07-5）：CLI 以非零退出码呈现
		if werr := internal.WriteRunReport(filepath.Join(prof.ResultsDir, runID), rep); werr != nil {
			fmt.Printf("summary.json 写入失败: %v\n", werr)
			return exitConfigError
		}
	}
	if err != nil {
		fmt.Printf("运行失败: %v（summary 已尽力写出）\n", err)
		return exitConfigError
	}
	fmt.Printf("outcome=%s stopReason=%s violations=%v\n", rep.Outcome, rep.StopReason, rep.Violations)
	fmt.Printf("summary: %s\n", filepath.Join(runDir, "summary.json"))
	switch rep.Outcome {
	case internal.OutcomePass:
		return exitOK
	case internal.OutcomeAborted:
		return exitAborted
	default:
		return exitNonPass
	}
}

// createRunIdentity 独占本轮目录，防止重复 runId 覆盖/互删另一轮的身份与报告。
// 预检不调用；runner 后续的 MkdirAll 可复用这里刚创建的目录。
func createRunIdentity(resultsDir, runID string) (string, error) {
	if runID == "" || runID == "." || runID == ".." || strings.ContainsAny(runID, "/\r\n") {
		return "", fmt.Errorf("runId 必须是单个目录名")
	}
	cmd := exec.Command("ps", "-p", strconv.Itoa(os.Getpid()), "-o", "lstart=")
	cmd.Env = append(os.Environ(), "LC_ALL=C")
	lstartOut, err := cmd.Output()
	start := strings.TrimSpace(string(lstartOut))
	if err != nil || start == "" {
		return "", fmt.Errorf("无法读取进程启动身份（ps lstart），拒绝运行")
	}
	executable, err := os.Executable()
	if err != nil {
		return "", fmt.Errorf("读取可执行文件路径: %w", err)
	}
	executable, err = filepath.EvalSymlinks(executable)
	if err != nil {
		return "", fmt.Errorf("解析可执行文件路径: %w", err)
	}
	if err := os.MkdirAll(resultsDir, 0o755); err != nil {
		return "", err
	}
	runDir := filepath.Join(resultsDir, runID)
	if err := os.Mkdir(runDir, 0o755); err != nil {
		return "", fmt.Errorf("本轮目录必须尚不存在，请使用新的 runId: %w", err)
	}
	// 四行=PID/runId/启动时间/真实可执行文件路径；不含任何凭据。
	pidData := fmt.Sprintf("%d\n%s\n%s\n%s\n", os.Getpid(), runID, start, executable)
	if err := os.WriteFile(filepath.Join(runDir, "pressure.pid"), []byte(pidData), 0o600); err != nil {
		_ = os.Remove(runDir) // 只移除本次刚创建且仍为空的目录。
		return "", err
	}
	return runDir, nil
}

// runRejudge ch08 v2：以场景感知门禁重算既有 summary 的 outcome/violations。
// 原始指标（reliability/connection/...）原样保留；仅更新判定字段并记录重判原因。
func runRejudge(path string) int {
	data, err := os.ReadFile(path)
	if err != nil {
		fmt.Printf("rejudge 读取失败: %v\n", err)
		return exitConfigError
	}
	var rep internal.RunReport
	if err := json.Unmarshal(data, &rep); err != nil {
		fmt.Printf("rejudge 解析失败: %v\n", err)
		return exitConfigError
	}
	scenario := rep.ScenarioID
	kind := scenario
	slo := internal.DefaultSLO()
	stats := rep.Stats
	if stats == nil {
		stats = &internal.ReconStats{}
	}
	oc, v := internal.JudgeOutcome(internal.JudgeInput{
		Scenario:   scenario,
		StopReason: rep.StopReason,
		Stats:      stats,
		Conn:       rep.Conn,
		SLO:        slo,
		CleanupOK:  rep.Cleanup.PendingEmpty && rep.Cleanup.GroupSlotsEmpty && rep.Cleanup.TimersStopped,
		Model:      internal.DeliveryModel{Kind: kind},
		EventsDropped: rep.EventsDropped,
	})
	fmt.Printf("rejudge: scenario=%s 原判定=%s %v → 新判定=%s %v\n", scenario, rep.Outcome, rep.Violations, oc, v)
	rep.OutcomeBeforeRejudge = rep.Outcome
	rep.ViolationsBeforeRejudge = rep.Violations
	rep.Outcome = oc
	rep.Violations = v
	rep.RejudgeNote = "v2 场景感知门禁（g1 群聊延迟门对齐计划 v1§6/v2§2：DelP99≤1s）；原始指标未变"
	out, err := json.MarshalIndent(rep, "", "  ")
	if err != nil {
		fmt.Printf("rejudge 序列化失败: %v\n", err)
		return exitConfigError
	}
	if err := os.WriteFile(path, out, 0o644); err != nil {
		fmt.Printf("rejudge 写回失败: %v\n", err)
		return exitConfigError
	}
	fmt.Println("rejudge 已写回:", path)
	return exitOK
}
