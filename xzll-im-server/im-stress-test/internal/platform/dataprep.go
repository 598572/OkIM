package platform

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"
)

// 造数输入生成的参数约束（对齐 gen-c1k-input.py 语义）。
var (
	usernameRe         = regexp.MustCompile(`^ch08_[a-z0-9_]{1,12}$`)
	batchIDRe          = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{3,63}$`)
	countMin, countMax = 1, 10000
)

// DataprepRequest 造数请求。
type DataprepRequest struct {
	BatchDir    string `json:"batchDir"`    // 新批次根（须 /home/xzll/ch08-*，不得与既有批次重合）
	BatchID     string `json:"batchId"`     // 如 ch08-c1k-20260908-k2
	Prefix      string `json:"prefix"`      // 用户名前缀（ch08_ 开头，全批次唯一）
	PhonePrefix string `json:"phonePrefix"` // 3 位号段（如 137），避开旧批次
	Count       int    `json:"count"`       // 1..10000
}

type inputUser struct {
	Username string `json:"username"`
	Password string `json:"password"`
	Phone    string `json:"phone"`
}

type prepareInput struct {
	BatchID          string      `json:"batchId"`
	Mode             string      `json:"mode"`
	Endpoint         string      `json:"endpoint"`
	RegisterEndpoint string      `json:"registerEndpoint"`
	RegisterKeyEnv   string      `json:"registerKeyEnv"`
	Users            []inputUser `json:"users"`
	StateFile        string      `json:"stateFile"`
	AccountsOut      string      `json:"accountsOut"`
	SummaryOut       string      `json:"summaryOut"`
}

func randPassword() string {
	b := make([]byte, 8)
	_, _ = rand.Read(b)
	return "P" + hex.EncodeToString(b) + "x1A"
}

// loadKnownUsers 扫描既有批次根 + 新批次自身，返回已占用 (手机号, 用户名) 集合（避让防撞）。
func loadKnownUsers(roots []string, newBatchDir string) (phones, names map[string]bool, err error) {
	phones, names = map[string]bool{}, map[string]bool{}
	scan := func(p string) {
		data, err := os.ReadFile(p)
		if err != nil {
			return
		}
		var in struct {
			Users []inputUser `json:"users"`
		}
		if json.Unmarshal(data, &in) == nil {
			for _, u := range in.Users {
				phones[u.Phone] = true
				names[u.Username] = true
			}
		}
	}
	for _, r := range roots {
		scan(filepath.Join(r, "data", "prepare.json"))
	}
	scan(filepath.Join(newBatchDir, "data", "prepare.json"))
	return phones, names, nil
}

// GenerateDataprepInput 生成造数输入 JSON（0600；已存在即拒绝——不覆盖任何旧证据）。
func (e *Executor) GenerateDataprepInput(req DataprepRequest) (string, error) {
	// batchDir 必须位于配置基路径下的 ch08-* 新目录（防穿越/防误写既有批次）
	if !strings.HasPrefix(req.BatchDir, e.cfg.BatchBase+"/ch08-") {
		return "", fmt.Errorf("batchDir 非法（须 %s/ch08-* 新目录）: %q", e.cfg.BatchBase, req.BatchDir)
	}
	if !batchIDRe.MatchString(req.BatchID) {
		return "", fmt.Errorf("batchId 非法: %q", req.BatchID)
	}
	if !usernameRe.MatchString(req.Prefix) {
		return "", fmt.Errorf("prefix 非法（须 ch08_ 开头字母数字下划线 ≤12 位）: %q", req.Prefix)
	}
	if !phoneSegRe.MatchString(req.PhonePrefix) {
		return "", fmt.Errorf("phonePrefix 非法（3 位号段，如 137）: %q", req.PhonePrefix)
	}
	if req.Count < countMin || req.Count > countMax {
		return "", fmt.Errorf("count 须在 [1,%d]", countMax)
	}
	inputPath := filepath.Join(req.BatchDir, "data", "prepare.json")
	if _, err := os.Stat(inputPath); err == nil {
		return "", fmt.Errorf("input 已存在，拒绝覆盖: %s", inputPath)
	}
	phones, names, err := loadKnownUsers(e.cfg.BatchRoots, req.BatchDir)
	if err != nil {
		return "", err
	}
	users := make([]inputUser, 0, req.Count)
	width := len(fmt.Sprintf("%d", req.Count))
	if width < 3 {
		width = 3
	}
	for i := 1; i <= req.Count; i++ {
		phone := fmt.Sprintf("%s%08d", req.PhonePrefix, i)
		if phones[phone] {
			return "", fmt.Errorf("手机号与既有批次冲突: %s（请换号段）", phone)
		}
		un := fmt.Sprintf("%s%0*d", req.Prefix, width, i)
		if names[un] {
			return "", fmt.Errorf("用户名与既有批次冲突: %s（请换前缀）", un)
		}
		users = append(users, inputUser{Username: un, Password: randPassword(), Phone: phone})
	}
	in := prepareInput{
		BatchID:          req.BatchID,
		Mode:             "accounts-only",
		Endpoint:         "http://192.168.1.101:8090",
		RegisterEndpoint: "http://192.168.1.131:18082",
		RegisterKeyEnv:   "PRESSURE_TEST_KEY",
		Users:            users,
		StateFile:        filepath.Join(req.BatchDir, "data", "state.json"),
		AccountsOut:      filepath.Join(req.BatchDir, "data", "accounts.csv"),
		SummaryOut:       filepath.Join(req.BatchDir, "data", "summary.json"),
	}
	if err := os.MkdirAll(filepath.Dir(inputPath), 0o700); err != nil {
		return "", err
	}
	raw, err := json.MarshalIndent(in, "", " ")
	if err != nil {
		return "", err
	}
	tmp := inputPath + ".tmp"
	if err := os.WriteFile(tmp, raw, 0o600); err != nil {
		return "", err
	}
	return inputPath, os.Rename(tmp, inputPath)
}

// loadEnvFile 读 KEY=VALUE 环境文件（不回显值）。
func loadEnvFile(path string) ([]string, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var kv []string
	for _, ln := range strings.Split(string(data), "\n") {
		ln = strings.TrimSpace(ln)
		if ln == "" || strings.HasPrefix(ln, "#") || !strings.Contains(ln, "=") {
			continue
		}
		k := strings.SplitN(ln, "=", 2)[0]
		if k == "PRESSURE_TEST_KEY" {
			kv = append(kv, ln)
		}
	}
	return kv, nil
}

// StartDataprep 对既有 input 发起造数（互斥：同时最多一个；密钥只经进程环境注入）。
func (e *Executor) StartDataprep(inputPath string) (int, error) {
	if !filepath.IsAbs(inputPath) || !strings.HasSuffix(inputPath, "prepare.json") {
		return 0, fmt.Errorf("input 须为绝对路径且指向 prepare.json: %q", inputPath)
	}
	if _, err := os.Stat(inputPath); err != nil {
		return 0, fmt.Errorf("input 不可读: %w", err)
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.active != "" {
		return 0, fmt.Errorf("%w: %s", errBusy, e.active)
	}
	var env []string
	if e.cfg.DataprepEnvFile != "" {
		kv, err := loadEnvFile(e.cfg.DataprepEnvFile)
		if err != nil || len(kv) == 0 {
			return 0, fmt.Errorf("造数密钥环境不可用（%s）: %w", e.cfg.DataprepEnvFile, err)
		}
		env = append(os.Environ(), kv...)
	}
	if err := e.cfg.ensureLogsDir(); err != nil {
		return 0, err
	}
	logPath := filepath.Join(e.cfg.logsDir(), fmt.Sprintf("dataprep-%d.log", time.Now().Unix()))
	pid, err := e.Cmd.Start(e.cfg.binDir(), logPath, env,
		e.cfg.prepareDataBin(), "-input", inputPath)
	if err != nil {
		return 0, err
	}
	e.active = "dataprep:" + inputPath
	go func() {
		for i := 0; i < 7200; i++ { // 上限 ~1 小时观察（造数 1 万约 17 分钟）
			if !e.Cmd.Alive(pid) {
				e.mu.Lock()
				if strings.HasPrefix(e.active, "dataprep:") {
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

// DataprepStatus 造数任务状态。
type DataprepStatus struct {
	Active bool   `json:"active"`
	Task   string `json:"task,omitempty"`
}

// DataprepStatus 当前造数状态（内存标记 + 进程探活）。
func (e *Executor) DataprepStatus() DataprepStatus {
	e.mu.Lock()
	defer e.mu.Unlock()
	if strings.HasPrefix(e.active, "dataprep:") {
		return DataprepStatus{Active: true, Task: e.active}
	}
	return DataprepStatus{}
}
