package internal

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net"
	"net/http"
	"net/http/pprof"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"time"

	"github.com/prometheus/client_golang/prometheus"
	"github.com/prometheus/client_golang/prometheus/promhttp"
)

var (
	ConnectionsActive = prometheus.NewGauge(prometheus.GaugeOpts{
		Name: "stress_connections_active",
		Help: "Current active WebSocket connections.",
	})

	ConnectionsSuccess = prometheus.NewCounter(prometheus.CounterOpts{
		Name: "stress_connections_success_total",
		Help: "Total successful connections.",
	})

	ConnectionsFailed = prometheus.NewCounterVec(prometheus.CounterOpts{
		Name: "stress_connections_failed_total",
		Help: "Total failed connections.",
	}, []string{"error_type"})

	MessagesSent = prometheus.NewCounterVec(prometheus.CounterOpts{
		Name: "stress_messages_sent_total",
		Help: "Total messages sent.",
	}, []string{"type"})

	MessagesReceived = prometheus.NewCounterVec(prometheus.CounterOpts{
		Name: "stress_messages_received_total",
		Help: "Total messages received.",
	}, []string{"type"})

	MessageLatencyMs = prometheus.NewHistogram(prometheus.HistogramOpts{
		Name:    "stress_message_latency_ms",
		Help:    "Message round-trip latency in milliseconds.",
		Buckets: []float64{1, 5, 10, 25, 50, 100, 250, 500, 1000, 2500, 5000},
	})

	ConnectDurationMs = prometheus.NewHistogram(prometheus.HistogramOpts{
		Name:    "stress_connect_duration_ms",
		Help:    "WebSocket connection establishment duration in milliseconds.",
		Buckets: []float64{5, 10, 25, 50, 100, 250, 500, 1000, 2500},
	})

	// ===== 契约版新增：登录 / ACK / 推送 / 协议错误 =====
	LoginOk = prometheus.NewCounter(prometheus.CounterOpts{
		Name: "stress_login_ok_total",
		Help: "Total successful real logins (POST /im-auth/oauth/token).",
	})

	LoginFail = prometheus.NewCounterVec(prometheus.CounterOpts{
		Name: "stress_login_fail_total",
		Help: "Total failed logins by reason class.",
	}, []string{"reason"})

	ServerAcksOk = prometheus.NewCounter(prometheus.CounterOpts{
		Name: "stress_server_ack_ok_total",
		Help: "Server ACKs (C2C_ACK status=1) matched by clientMsgId.",
	})

	ServerAckTimeouts = prometheus.NewCounter(prometheus.CounterOpts{
		Name: "stress_server_ack_timeout_total",
		Help: "Server ACK waits timed out.",
	})

	AckLatencyMs = prometheus.NewHistogram(prometheus.HistogramOpts{
		Name:    "stress_server_ack_latency_ms",
		Help:    "Send-to-server-ack latency in milliseconds.",
		Buckets: []float64{5, 10, 25, 50, 100, 250, 500, 1000, 2500, 5000, 10000},
	})

	PushReceived = prometheus.NewCounter(prometheus.CounterOpts{
		Name: "stress_push_received_total",
		Help: "C2C_MSG_PUSH frames received from server.",
	})

	PushDuplicates = prometheus.NewCounter(prometheus.CounterOpts{
		Name: "stress_push_duplicate_total",
		Help: "Duplicate pushes (server retry) detected by msgId.",
	})

	ClientAcksSent = prometheus.NewCounter(prometheus.CounterOpts{
		Name: "stress_client_ack_sent_total",
		Help: "Client ACKs (C2C_ACK status=3, from/to swapped) replied to pushes.",
	})

	ReadReceiptsSent = prometheus.NewCounter(prometheus.CounterOpts{
		Name: "stress_read_receipts_sent_total",
		Help: "T1: throttled read-receipt frames (type=14) sent upstream.",
	})

	ReadReceiptPushes = prometheus.NewCounter(prometheus.CounterOpts{
		Name: "stress_read_receipt_pushes_total",
		Help: "T1: read-receipt pushes (type=15) received from server.",
	})

	SendFailures = prometheus.NewCounterVec(prometheus.CounterOpts{
		Name: "stress_send_fail_total",
		Help: "Frame write failures by kind.",
	}, []string{"kind"})

	ProtocolErrors = prometheus.NewCounterVec(prometheus.CounterOpts{
		Name: "stress_protocol_error_total",
		Help: "Protocol parse/match errors by kind.",
	}, []string{"kind"})
)

// ===== B 批：profile 路径低基数事件计数（与 legacy 指标分名，不混算）=====
// 无 UID/messageId/runId 等无界标签；kind/reason 为有界枚举。
var (
	ProfileScheduled = prometheus.NewCounter(prometheus.CounterOpts{
		Name: "stress_profile_messages_scheduled_total",
		Help: "Profile runs: messages placed on the send plan (offered rate).",
	})

	ProfileStarted = prometheus.NewCounter(prometheus.CounterOpts{
		Name: "stress_profile_messages_started_total",
		Help: "Profile runs: send attempts initiated (EvStart).",
	})

	ProfileNotStarted = prometheus.NewCounterVec(prometheus.CounterOpts{
		Name: "stress_profile_messages_not_started_total",
		Help: "Profile runs: planned but not started, by bounded reason.",
	}, []string{"reason"})

	ProfileConfirms = prometheus.NewCounter(prometheus.CounterOpts{
		Name: "stress_profile_confirms_total",
		Help: "Profile runs: server confirms matched to a real pending send.",
	})

	ProfileConfirmTimeouts = prometheus.NewCounter(prometheus.CounterOpts{
		Name: "stress_profile_confirm_timeouts_total",
		Help: "Profile runs: confirm waits timed out.",
	})

	ProfilePush = prometheus.NewCounterVec(prometheus.CounterOpts{
		Name: "stress_profile_push_total",
		Help: "Profile runs: pushes received, by kind (c2c/group).",
	}, []string{"kind"})

	ProfileDeliveryAcks = prometheus.NewCounterVec(prometheus.CounterOpts{
		Name: "stress_profile_delivery_acks_total",
		Help: "Profile runs: delivery ACKs written, by kind (c2c/group).",
	}, []string{"kind"})

	ProfileConfirmLatencyMs = prometheus.NewHistogram(prometheus.HistogramOpts{
		Name:    "stress_profile_confirm_latency_ms",
		Help:    "Profile runs: real matched send-start to confirm latency (ms).",
		Buckets: []float64{5, 10, 25, 50, 100, 250, 500, 1000, 2500, 5000, 10000},
	})

	// StressEventsDropped 事件管道溢出计数（G4）：Grafana 运行中可见——
	// >0 即证据不完整（INCONCLUSIVE），不必等 run 结束才知道。
	StressEventsDropped = prometheus.NewGauge(prometheus.GaugeOpts{
		Name: "stress_events_dropped_total",
		Help: "Profile runs: events dropped by the sink pipeline (any >0 means INCONCLUSIVE).",
	})
)

func init() {
	prometheus.MustRegister(
		ConnectionsActive,
		ConnectionsSuccess,
		ConnectionsFailed,
		MessagesSent,
		MessagesReceived,
		MessageLatencyMs,
		ConnectDurationMs,
		LoginOk,
		LoginFail,
		ServerAcksOk,
		ServerAckTimeouts,
		AckLatencyMs,
		PushReceived,
		PushDuplicates,
		ClientAcksSent,
		ReadReceiptsSent,
		ReadReceiptPushes,
		SendFailures,
		ProtocolErrors,
		ProfileScheduled,
		ProfileStarted,
		ProfileNotStarted,
		ProfileConfirms,
		ProfileConfirmTimeouts,
		ProfilePush,
		ProfileDeliveryAcks,
		ProfileConfirmLatencyMs,
		StressEventsDropped,
	)
}

// StartMetricsServer 启动 Prometheus 指标 HTTP 服务（legacy 冒烟路径；行为保持不变）
func StartMetricsServer(addr string) {
	http.Handle("/metrics", promhttp.Handler())
	go func() {
		if err := http.ListenAndServe(addr, nil); err != nil {
			log.Fatalf("Metrics server failed: %v", err)
		}
	}()
	log.Printf("Metrics server started on %s", addr)
}

// LiveState 运行期实时状态（ch08 批 E G1）：/live 端点合并 Prometheus 计数与
// 事件管道内部量，压测进行中即可从外部看到发送/确认速率与积压（不再等 run 结束）。
type LiveState struct {
	RunID     string
	StartedAt time.Time
	Log       *EventLog
	Col       *Collector
}

var liveState atomic.Pointer[LiveState]

// SetLiveState 公布本轮实时状态（runner 在 EventLog/Collector 建好后调用）。
func SetLiveState(s *LiveState) { liveState.Store(s) }

// buildProfileMux profile 路径的 HTTP 面：/metrics + pprof + /live（G1）。
func buildProfileMux() *http.ServeMux {
	mux := http.NewServeMux()
	mux.Handle("/metrics", promhttp.Handler())
	mux.HandleFunc("/debug/pprof/", pprof.Index)
	mux.HandleFunc("/debug/pprof/cmdline", pprof.Cmdline)
	mux.HandleFunc("/debug/pprof/profile", pprof.Profile)
	mux.HandleFunc("/debug/pprof/symbol", pprof.Symbol)
	mux.HandleFunc("/debug/pprof/trace", pprof.Trace)
	mux.HandleFunc("/live", handleLive)
	return mux
}

// handleLive 实时快照：Prometheus 计数（含向量按 label 展开）+ 事件管道内部量。
// 只读、无锁竞争（计数均为原子），可在压测高峰期安全轮询。
func handleLive(w http.ResponseWriter, _ *http.Request) {
	out := map[string]interface{}{}
	mfs, err := prometheus.DefaultGatherer.Gather()
	if err == nil {
		for _, mf := range mfs {
			name := mf.GetName()
			for _, m := range mf.GetMetric() {
				key := name
				labels := m.GetLabel()
				if len(labels) > 0 {
					ls := ""
					for _, lp := range labels {
						ls += lp.GetValue() + ","
					}
					key = name + "{" + strings.TrimSuffix(ls, ",") + "}"
				}
				// 零值也保留：/live 要如实呈现「没有发生」（如 not_started=0）
				if c := m.GetCounter(); c != nil {
					out[key] = c.GetValue()
				} else if g := m.GetGauge(); g != nil {
					out[key] = g.GetValue()
				}
			}
		}
	}
	if s := liveState.Load(); s != nil {
		out["run_id"] = s.RunID
		if !s.StartedAt.IsZero() {
			out["uptime_sec"] = time.Since(s.StartedAt).Seconds()
		}
		events := map[string]interface{}{}
		if s.Log != nil {
			marshalNs, writeNs := s.Log.StageNanos()
			events["dropped"] = s.Log.Dropped()
			events["chan_depth"] = s.Log.ChanDepth()
			events["healthy"] = s.Log.Healthy()
			events["marshal_nanos_total"] = marshalNs
			events["write_nanos_total"] = writeNs
		}
		if s.Col != nil {
			events["dedup_overflow"] = s.Col.DedupOverflow()
		}
		out["events"] = events
	} else {
		out["run_id"] = ""
	}
	w.Header().Set("Content-Type", "application/json")
	data, merr := json.Marshal(out)
	if merr != nil {
		http.Error(w, merr.Error(), http.StatusInternalServerError)
		return
	}
	_, _ = w.Write(data)
}

// StartProfileMetrics 启动 profile 路径的 /metrics 监听（B 批）。
// 同步绑定：端口占用/权限失败立即返回错误（调用方同步非零退出，不在 goroutine Fatalf）；
// 本地 ServeMux（不注册全局默认 mux，避免重复注册 panic）；返回有界关闭函数，
// 正常/失败/取消路径均回收端口。返回 nil closer 仅当出错。
func StartProfileMetrics(addr string) (func() error, error) {
	mux := buildProfileMux()
	ln, err := net.Listen("tcp", addr) // 同步绑定：失败即刻可知
	if err != nil {
		return nil, fmt.Errorf("指标监听绑定失败 %s: %w", addr, err)
	}
	srv := &http.Server{Handler: mux, ReadHeaderTimeout: 5 * time.Second}
	done := make(chan struct{})
	go func() { // 仅 Serve 在 goroutine：绑定已完成，错误只会是关闭类，记录不致命
		_ = srv.Serve(ln)
		close(done)
	}()
	stop := func() error {
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		defer cancel()
		serr := srv.Shutdown(ctx)
		if errors.Is(serr, context.DeadlineExceeded) {
			srv.Close() // 兜底：强收未完成的已接受连接（半开请求不遗留）
		}
		select {
		case <-done:
		case <-time.After(3 * time.Second):
		}
		return nil // 兜底完成后端口已回收；超时属预期路径而非失败
	}
	log.Printf("Profile metrics listening on %s", addr)
	return stop, nil
}

// WriteSummary 把关键指标快照写入 <runDir>/summary.json（凭据不涉及；冒烟回执用）
func WriteSummary(runDir string) {
	mfs, err := prometheus.DefaultGatherer.Gather()
	if err != nil {
		log.Printf("采集指标快照失败: %v", err)
		return
	}
	summary := map[string]interface{}{"written_at": time.Now().Format(time.RFC3339)}
	for _, mf := range mfs {
		name := mf.GetName()
		switch name {
		case "stress_connections_active", "stress_connections_success_total",
			"stress_login_ok_total", "stress_server_ack_ok_total",
			"stress_server_ack_timeout_total", "stress_push_received_total",
			"stress_push_duplicate_total", "stress_client_ack_sent_total":
			if metric := mf.GetMetric(); len(metric) > 0 {
				if g := metric[0].GetGauge(); g != nil {
					summary[name] = g.GetValue()
				} else if c := metric[0].GetCounter(); c != nil {
					summary[name] = c.GetValue()
				}
			}
		case "stress_connections_failed_total", "stress_messages_sent_total",
			"stress_messages_received_total", "stress_login_fail_total",
			"stress_protocol_error_total", "stress_send_fail_total":
			byLabel := map[string]float64{}
			for _, m := range mf.GetMetric() {
				key := ""
				for _, lp := range m.GetLabel() {
					key += lp.GetValue() + ","
				}
				key = strings.TrimSuffix(key, ",")
				if c := m.GetCounter(); c != nil {
					byLabel[key] = c.GetValue()
				}
			}
			summary[name] = byLabel
		}
	}
	data, err := json.MarshalIndent(summary, "", "  ")
	if err != nil {
		log.Printf("序列化 summary 失败: %v", err)
		return
	}
	path := filepath.Join(runDir, "summary.json")
	if err := os.WriteFile(path, data, 0o644); err != nil {
		log.Printf("写 summary 失败: %v", err)
		return
	}
	log.Printf("指标快照已写入 %s", path)
}
