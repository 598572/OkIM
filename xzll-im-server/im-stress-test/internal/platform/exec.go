package platform

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

// 压测 runId 与 profile 文件名白名单（防注入/防穿越；与 stop-pressure.sh 同款约束）。
var (
	runIDRe    = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{0,63}$`)
	profileRe  = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._-]{0,63}\.properties$`)
	phoneSegRe = regexp.MustCompile(`^1[3-9][0-9]$`)
)

// errBusy 平台级互斥：同一时刻最多一个压测 run / 一个造数任务。
var errBusy = errors.New("已有任务在运行（同一时刻只允许一个压测/一个造数）")

// sleepFn 可注入的睡眠（测试加速轮询）。
var sleepFn = time.Sleep

// Commander 进程启动抽象（测试注入用）。
type Commander interface {
	// Start 启动脱离会话的子进程：setsid + nofile 提额，stdout/err 追加到 logPath，返回 PID。
	Start(dir, logPath string, env []string, argv ...string) (int, error)
	// Alive 探活。
	Alive(pid int) bool
}

// realCommander 生产实现（setsid/rlimit 的平台相关实现见 exec_linux.go / exec_other.go）。
type realCommander struct{}

func (realCommander) Start(dir, logPath string, env []string, argv ...string) (int, error) {
	return startDetached(dir, logPath, env, argv...)
}

func (realCommander) Alive(pid int) bool { return alive(pid) }

// Executor 受控执行层。
type Executor struct {
	cfg    *Config
	Cmd    Commander
	mu     sync.Mutex
	active string // "run:<runId>" / "dataprep:<batchId>"；空=空闲
}

func NewExecutor(cfg *Config) *Executor {
	return &Executor{cfg: cfg, Cmd: realCommander{}}
}

func validateRunID(runID string) error {
	if !runIDRe.MatchString(runID) {
		return fmt.Errorf("runId 非法（须 ^[a-z0-9][a-z0-9-]{0,63}$）: %q", runID)
	}
	return nil
}

func (e *Executor) resolveProfile(name string) (string, error) {
	if !profileRe.MatchString(name) {
		return "", fmt.Errorf("profile 名非法: %q", name)
	}
	p := filepath.Join(e.cfg.profilesDir(), name)
	if filepath.Dir(p) != e.cfg.profilesDir() {
		return "", fmt.Errorf("profile 路径穿越拒绝: %q", name)
	}
	if _, err := os.Stat(p); err != nil {
		return "", fmt.Errorf("profile 不存在: %s", name)
	}
	return p, nil
}

// statusViaExitStatus 解析 exit-status：返回 (state, childPid)。
func statusViaExitStatus(root, runID string) (string, int, error) {
	data, err := os.ReadFile(filepath.Join(root, "runs", runID+".exit-status"))
	if err != nil {
		if os.IsNotExist(err) {
			return "", 0, nil
		}
		return "", 0, err
	}
	state, pid := "", 0
	for _, ln := range strings.Split(string(data), "\n") {
		k, v, ok := strings.Cut(ln, "=")
		if !ok {
			continue
		}
		switch k {
		case "state":
			state = strings.TrimSpace(v)
		case "child_pid":
			pid, _ = strconv.Atoi(strings.TrimSpace(v))
		}
	}
	return state, pid, nil
}

// isLiveState claimed/running 都算在跑（claimed=已认领未写 running，同样不许并发起跑）。
func isLiveState(state string) bool { return state == "claimed" || state == "running" }

// findRunning 扫描全部 exit-status，返回仍在跑的 runId（空=空闲）。
func (e *Executor) findRunning() (string, error) {
	entries, err := os.ReadDir(e.cfg.runsDir())
	if err != nil {
		if os.IsNotExist(err) {
			return "", nil
		}
		return "", err
	}
	for _, en := range entries {
		if !strings.HasSuffix(en.Name(), ".exit-status") {
			continue
		}
		runID := strings.TrimSuffix(en.Name(), ".exit-status")
		state, pid, err := statusViaExitStatus(e.cfg.Root, runID)
		if err != nil || !isLiveState(state) {
			continue
		}
		if e.Cmd.Alive(pid) {
			return runID, nil
		}
	}
	return "", nil
}

// StartRun 起跑一轮压测（互斥：平台同时最多一个 run）。
// 互斥真相源是 exit-status 文件（平台重启后仍成立）；内存 active 只是本进程内的快速短路。
func (e *Executor) StartRun(profile, runID string) (int, error) {
	if err := validateRunID(runID); err != nil {
		return 0, err
	}
	profPath, err := e.resolveProfile(profile)
	if err != nil {
		return 0, err
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.active != "" {
		return 0, fmt.Errorf("%w: %s", errBusy, e.active)
	}
	if rid, err := e.findRunning(); err != nil {
		return 0, err
	} else if rid != "" {
		return 0, fmt.Errorf("%w: runId=%s", errBusy, rid)
	}
	if err := e.cfg.ensureLogsDir(); err != nil {
		return 0, err
	}
	logPath := filepath.Join(e.cfg.logsDir(), runID+".log")
	pid, err := e.Cmd.Start(e.cfg.Root, logPath, nil,
		e.cfg.runPressureScript(), "--profile", profPath, "--run-id", runID)
	if err != nil {
		return 0, err
	}
	e.active = "run:" + runID
	// 后台观察：本轮进入 exited 后清理内存标记（供下一轮起跑；文件真相源兜底）。
	go func() {
		for i := 0; i < 2400; i++ { // 上限 ~20 分钟（超过即交给文件真相源）
			state, _, _ := statusViaExitStatus(e.cfg.Root, runID)
			if state == "exited" || (state != "claimed" && state != "running" && i > 10) {
				e.mu.Lock()
				if e.active == "run:"+runID {
					e.active = ""
				}
				e.mu.Unlock()
				return
			}
			sleepFn(500 * time.Millisecond)
		}
	}()
	return pid, nil
}

// StopRun 定向停止（身份三要素校验由 stop-pressure.sh 负责，平台透传 runId）。
func (e *Executor) StopRun(runID string) (string, error) {
	if err := validateRunID(runID); err != nil {
		return "", err
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.active != "" && e.active != "run:"+runID {
		return "", fmt.Errorf("%w: %s", errBusy, e.active)
	}
	out, err := exec.Command(e.cfg.stopPressureScript(), "--run-id", runID).CombinedOutput()
	if e.active == "run:"+runID {
		e.active = ""
	}
	return string(out), err
}

// RunLog 读取 run 日志尾部（maxBytes 限量）。
func (e *Executor) RunLog(runID string, maxBytes int64) ([]byte, error) {
	if err := validateRunID(runID); err != nil {
		return nil, err
	}
	return tailFile(filepath.Join(e.cfg.logsDir(), runID+".log"), maxBytes)
}

// DataprepLog 读取最新造数日志尾部。
func (e *Executor) DataprepLog(maxBytes int64) ([]byte, error) {
	entries, err := os.ReadDir(e.cfg.logsDir())
	if err != nil {
		if os.IsNotExist(err) {
			return []byte("(暂无日志)"), nil
		}
		return nil, err
	}
	latest := ""
	for _, en := range entries {
		if !en.IsDir() && strings.HasPrefix(en.Name(), "dataprep-") && strings.HasSuffix(en.Name(), ".log") {
			if en.Name() > latest {
				latest = en.Name()
			}
		}
	}
	if latest == "" {
		return []byte("(暂无日志)"), nil
	}
	return tailFile(filepath.Join(e.cfg.logsDir(), latest), maxBytes)
}

// tailFile 读文件尾部 maxBytes。
func tailFile(p string, maxBytes int64) ([]byte, error) {
	data, err := os.ReadFile(p)
	if err != nil {
		if os.IsNotExist(err) {
			return []byte("(暂无日志)"), nil
		}
		return nil, err
	}
	if int64(len(data)) > maxBytes {
		data = data[len(data)-int(maxBytes):]
	}
	return data, nil
}
