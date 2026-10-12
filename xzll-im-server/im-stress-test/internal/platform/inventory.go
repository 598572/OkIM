package platform

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
)

// ProfileInfo profiles 列表展示字段（从 .properties 解析关键字段）。
type ProfileInfo struct {
	File              string `json:"file"`
	ScenarioID        string `json:"scenarioId"`
	Target            string `json:"target,omitempty"`
	Connections       int    `json:"connections"`
	MessageRatePerSec int    `json:"messageRatePerSec"`
	MaxRunSec         int    `json:"maxRunSec"`
	RampUpPerSec      int    `json:"rampUpPerSec"`
	CalibrationRun    bool   `json:"calibrationRun"`
	// 阶段时长（秒）：前端进度条计算用
	RampSecEst int `json:"rampSecEst"`
	WarmupSec  int `json:"warmupSec"`
	SteadySec  int `json:"steadySec"`
	DrainSec   int `json:"drainSec"`
	CleanupSec int `json:"cleanupSec"`
	// 账号文件就绪检查
	AccountsFile     string `json:"accountsFile,omitempty"`
	AccountFileReady bool   `json:"accountFileReady"`
}

// ListProfiles 列出全部 profile（按文件名排序）。
func (e *Executor) ListProfiles() ([]ProfileInfo, error) {
	entries, err := os.ReadDir(e.cfg.profilesDir())
	if err != nil {
		return nil, err
	}
	out := make([]ProfileInfo, 0, len(entries))
	for _, en := range entries {
		name := en.Name()
		if en.IsDir() || !strings.HasSuffix(name, ".properties") {
			continue
		}
		info := ProfileInfo{File: name}
		data, err := os.ReadFile(filepath.Join(e.cfg.profilesDir(), name))
		if err == nil {
			for _, ln := range strings.Split(string(data), "\n") {
				ln = strings.TrimSpace(ln)
				if ln == "" || strings.HasPrefix(ln, "#") {
					continue
				}
				k, v, ok := strings.Cut(ln, "=")
				if !ok {
					continue
				}
				k, v = strings.TrimSpace(k), strings.TrimSpace(v)
				switch k {
				case "scenarioId":
					info.ScenarioID = v
				case "target":
					info.Target = v
				case "connections":
					info.Connections, _ = strconv.Atoi(v)
				case "messageRatePerSec":
					info.MessageRatePerSec, _ = strconv.Atoi(v)
				case "maxRunSec":
					info.MaxRunSec, _ = strconv.Atoi(v)
				case "rampUpPerSec":
					info.RampUpPerSec, _ = strconv.Atoi(v)
				case "calibrationRun":
					info.CalibrationRun = v == "true"
				case "warmupSec":
					info.WarmupSec, _ = strconv.Atoi(v)
				case "steadySec":
					info.SteadySec, _ = strconv.Atoi(v)
				case "drainSec":
					info.DrainSec, _ = strconv.Atoi(v)
				case "cleanupTimeoutSec":
					info.CleanupSec, _ = strconv.Atoi(v)
				case "accountsFile":
					info.AccountsFile = v
				}
			}
		}
		// 爬坡时长估算（ceil(连接数/速率)）
		ramp := info.RampUpPerSec
		if ramp < 1 {
			ramp = 1
		}
		info.RampSecEst = (info.Connections + ramp - 1) / ramp
		// 账号文件就绪检查（相对路径按根目录解析）
		if info.AccountsFile != "" {
			af := info.AccountsFile
			if !filepath.IsAbs(af) {
				af = filepath.Join(e.cfg.Root, af)
			}
			if fi, err := os.Stat(af); err == nil && fi.Mode().IsRegular() {
				info.AccountFileReady = true
			}
		}
		out = append(out, info)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].File < out[j].File })
	return out, nil
}

// RunInfo 历史档案列表行。
type RunInfo struct {
	RunID       string  `json:"runId"`
	State       string  `json:"state"` // running / exited / claimed
	PID         int     `json:"pid,omitempty"`
	ExitCode    *int    `json:"exitCode,omitempty"`
	Outcome     string  `json:"outcome,omitempty"`
	StopReason  string  `json:"stopReason,omitempty"`
	Violations  []string `json:"violations,omitempty"`
	Scenario    string  `json:"scenario,omitempty"`
	Connections int     `json:"connections,omitempty"`
	LoginOK     int64   `json:"loginOk,omitempty"`
	HandshakeOK int64   `json:"handshakeOk,omitempty"`
	SteadyMin   int64   `json:"steadyMinOnline,omitempty"`
	AbnDisc     int64   `json:"abnormalDisconnects,omitempty"`
	ConfirmRate float64 `json:"confirmRate,omitempty"`
	Missing     int64   `json:"missingCount,omitempty"`
	DeliveryP99 *float64 `json:"deliveryP99Ms,omitempty"`
	AckP99      *float64 `json:"ackP99Ms,omitempty"`
	StartUTC    string  `json:"startUtc,omitempty"`
	EndUTC      string  `json:"endUtc,omitempty"`
}

// exitStatusFile exit-status 键值解析。
type exitStatusFile map[string]string

func readExitStatus(path string) (exitStatusFile, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	m := exitStatusFile{}
	for _, ln := range strings.Split(string(data), "\n") {
		k, v, ok := strings.Cut(ln, "=")
		if ok {
			m[strings.TrimSpace(k)] = strings.TrimSpace(v)
		}
	}
	return m, nil
}

// ListRuns 汇总 runs/ 全部轮次（新→旧）。同一 runID 的目录行与 exit-status 行合并为一行。
func (e *Executor) ListRuns() ([]RunInfo, error) {
	entries, err := os.ReadDir(e.cfg.runsDir())
	if err != nil {
		if os.IsNotExist(err) {
			return []RunInfo{}, nil
		}
		return nil, err
	}
	rows := map[string]*RunInfo{}
	mergeExit := func(info *RunInfo, runID string) {
		if es, err := readExitStatus(filepath.Join(e.cfg.runsDir(), runID+".exit-status")); err == nil {
			info.State = es["state"]
			info.PID, _ = strconv.Atoi(es["child_pid"])
			if ec, err := strconv.Atoi(es["exit_code"]); err == nil {
				info.ExitCode = &ec
			}
			info.StartUTC = es["start_utc"]
			info.EndUTC = es["end_utc"]
		}
	}
	for _, en := range entries {
		name := en.Name()
		if en.IsDir() || !strings.HasSuffix(name, ".exit-status") {
			continue
		}
		runID := strings.TrimSuffix(name, ".exit-status")
		info := RunInfo{RunID: runID, State: "unknown"}
		mergeExit(&info, runID)
		if info.State == "running" || info.State == "claimed" {
			if state, pid, _ := statusViaExitStatus(e.cfg.Root, runID); !isLiveState(state) || !e.Cmd.Alive(pid) {
				info.State = "stale"
			}
		}
		rows[runID] = &info
	}
	for _, en := range entries {
		if !en.IsDir() {
			continue
		}
		sumPath := filepath.Join(e.cfg.runsDir(), en.Name(), "summary.json")
		data, err := os.ReadFile(sumPath)
		if err != nil {
			continue // 无 summary 的目录交给 exit-status 行展示
		}
		info := RunInfo{RunID: en.Name()}
		if err := applySummary(&info, data); err != nil {
			continue
		}
		mergeExit(&info, en.Name())
		rows[en.Name()] = &info // summary 行信息更全，覆盖 exit-status 行
	}
	out := make([]RunInfo, 0, len(rows))
	for _, r := range rows {
		out = append(out, *r)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].RunID > out[j].RunID })
	return out, nil
}

// applySummary 从 summary.json 提取展示字段（宽容解析：缺字段不报错）。
func applySummary(info *RunInfo, data []byte) error {
	var s struct {
		Outcome     string `json:"outcome"`
		StopReason  string `json:"stopReason"`
		Violations  []string `json:"violations"`
		Connection  struct {
			LoginOK             int64 `json:"LoginOK"`
			LoginAttempts       int64 `json:"LoginAttempts"`
			HandshakeOK         int64 `json:"HandshakeOK"`
			TargetOnline        int64 `json:"TargetOnline"`
			SteadyMinOnline     int64 `json:"SteadyMinOnline"`
			AbnormalDisconnects int64 `json:"AbnormalDisconnects"`
		} `json:"connection"`
		Reliability struct {
			SteadyConfirmRate float64  `json:"SteadyConfirmRate"`
			MissingCount     int64    `json:"MissingCount"`
			DeliveryP99Ms    *float64 `json:"DeliveryP99Ms"`
			AckP99Ms         *float64 `json:"AckP99Ms"`
		} `json:"reliability"`
	}
	if err := json.Unmarshal(data, &s); err != nil {
		return fmt.Errorf("summary 解析失败: %w", err)
	}
	info.Outcome = s.Outcome
	info.StopReason = s.StopReason
	info.Violations = s.Violations
	info.LoginOK = s.Connection.LoginOK
	info.Connections = int(s.Connection.TargetOnline)
	info.HandshakeOK = s.Connection.HandshakeOK
	info.SteadyMin = s.Connection.SteadyMinOnline
	info.AbnDisc = s.Connection.AbnormalDisconnects
	info.ConfirmRate = s.Reliability.SteadyConfirmRate
	info.Missing = s.Reliability.MissingCount
	info.DeliveryP99 = s.Reliability.DeliveryP99Ms
	info.AckP99 = s.Reliability.AckP99Ms
	return nil
}

// BatchInfo 批次账号概要。
type BatchInfo struct {
	Root        string `json:"root"`
	BatchID     string `json:"batchId"`
	Users       int    `json:"users"`
	Endpoint    string `json:"endpoint,omitempty"`
	GeneratedAt string `json:"generatedAt,omitempty"`
	SummaryOK   bool   `json:"summaryOk"`
	DirError    string `json:"dirError,omitempty"`
}

// ListBatches 列出配置的批次根概要。
func (e *Executor) ListBatches(roots []string) ([]BatchInfo, error) {
	out := make([]BatchInfo, 0, len(roots))
	for _, root := range roots {
		b := BatchInfo{Root: root}
		data, err := os.ReadFile(filepath.Join(root, "data", "summary.json"))
		if err != nil {
			if os.IsNotExist(err) {
				b.DirError = "无 summary.json"
			} else {
				b.DirError = err.Error()
			}
			out = append(out, b)
			continue
		}
		var s struct {
			BatchID    string `json:"batchId"`
			Users      int    `json:"users"`
			Endpoint   string `json:"endpoint"`
			GeneratedAt string `json:"generatedAt"`
		}
		if err := json.Unmarshal(data, &s); err != nil {
			b.DirError = "summary 解析失败"
			out = append(out, b)
			continue
		}
		b.BatchID, b.Users, b.Endpoint, b.GeneratedAt, b.SummaryOK =
			s.BatchID, s.Users, s.Endpoint, s.GeneratedAt, true
		out = append(out, b)
	}
	return out, nil
}
