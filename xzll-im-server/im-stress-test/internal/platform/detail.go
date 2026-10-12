package platform

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

// RunDetail 轮次详情：完整 summary + 退出记录 + Grafana 时间窗。
type RunDetail struct {
	RunID   string          `json:"runId"`
	State   string          `json:"state"`
	Summary json.RawMessage `json:"summary,omitempty"`
	SummaryMissing bool    `json:"summaryMissing,omitempty"`
	Exit    exitStatusFile  `json:"exit,omitempty"`
	Windows []json.RawMessage `json:"windows,omitempty"`
	// Grafana 时间窗（毫秒 epoch；前端拼接跳转链接）
	GrafanaFromMs *int64 `json:"grafanaFromMs,omitempty"`
	GrafanaToMs   *int64 `json:"grafanaToMs,omitempty"`
}

// RunDetail 返回轮次详情（summary 原文 + windows 原文 + 退出记录 + Grafana 窗口）。
func (e *Executor) RunDetail(runID string) (*RunDetail, error) {
	if err := validateRunID(runID); err != nil {
		return nil, err
	}
	d := &RunDetail{RunID: runID, State: "unknown"}
	if es, err := readExitStatus(filepath.Join(e.cfg.runsDir(), runID+".exit-status")); err == nil {
		d.Exit = es
		d.State = es["state"]
	}
	if isLiveState(d.State) {
		if _, pid, err := statusViaExitStatus(e.cfg.Root, runID); err == nil && !e.Cmd.Alive(pid) {
			d.State = "stale"
		}
	}
	if data, err := os.ReadFile(filepath.Join(e.cfg.runsDir(), runID, "summary.json")); err == nil {
		d.Summary = json.RawMessage(data)
	} else if os.IsNotExist(err) {
		d.SummaryMissing = true
	}
	// windows.jsonl：每行一个窗口对象（计划/实际启动/在线量）
	if data, err := os.ReadFile(filepath.Join(e.cfg.runsDir(), runID, "windows.jsonl")); err == nil {
		for _, ln := range strings.Split(string(data), "\n") {
			ln = strings.TrimSpace(ln)
			if ln == "" {
				continue
			}
			d.Windows = append(d.Windows, json.RawMessage(ln))
		}
	}
	// Grafana 时间窗：start_epoch/end_epoch（秒）→ 毫秒
	if es, err := readExitStatus(filepath.Join(e.cfg.runsDir(), runID+".exit-status")); err == nil {
		if s, err1 := strconvParseInt(es["start_epoch"]); err1 == nil {
			from := (s - 30) * 1000 // 前推 30s 覆盖基线
			d.GrafanaFromMs = &from
		}
		if s, err2 := strconvParseInt(es["end_epoch"]); err2 == nil {
			to := (s + 30) * 1000 // 后推 30s 覆盖清理
			d.GrafanaToMs = &to
		}
	}
	return d, nil
}

func strconvParseInt(s string) (int64, error) {
	var v int64
	_, err := fmt.Sscanf(strings.TrimSpace(s), "%d", &v)
	return v, err
}

// PreflightResult 预检结果。
type PreflightResult struct {
	OK     bool   `json:"ok"`
	Output string `json:"output"`
}

// Preflight 起跑前只读预检：执行 im-stress-test -profile X -preflight（30s 超时）。
func (e *Executor) Preflight(profile string) (*PreflightResult, error) {
	profPath, err := e.resolveProfile(profile)
	if err != nil {
		return nil, err
	}
	bin := filepath.Join(e.cfg.binDir(), "im-stress-test")
	if _, err := os.Stat(bin); err != nil {
		return nil, fmt.Errorf("压测器二进制缺失: %s", bin)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, bin, "-profile", profPath, "-preflight")
	cmd.Dir = e.cfg.Root
	out, err := cmd.CombinedOutput()
	ok := ctx.Err() == nil && (err == nil || strings.Contains(string(out), "preflight 通过"))
	return &PreflightResult{OK: ok, Output: string(out)}, nil
}
