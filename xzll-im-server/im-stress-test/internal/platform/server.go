package platform

import (
	"encoding/json"
	"io/fs"
	"log"
	"net/http"
	"net/http/httputil"
	"net/url"
	"strconv"
)

// Server 平台 HTTP 服务。
type Server struct {
	cfg    *Config
	ex     *Executor
	mux    *http.ServeMux
	static fs.FS
}

func NewServer(cfg *Config, ex *Executor, staticFS fs.FS) *Server {
	s := &Server{cfg: cfg, ex: ex, mux: http.NewServeMux(), static: staticFS}
	s.routes()
	return s
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func writeErr(w http.ResponseWriter, code int, err error) {
	writeJSON(w, code, map[string]string{"error": err.Error()})
}

func (s *Server) routes() {
	m := s.mux
	m.Handle("GET /", http.FileServer(http.FS(s.static)))
	m.HandleFunc("GET /api/profiles", s.handleProfiles)
	m.HandleFunc("GET /api/runs", s.handleRuns)
	m.HandleFunc("GET /api/runs/log", s.handleRunLog)
	m.HandleFunc("GET /api/runs/{id}", s.handleRunDetail)
	m.HandleFunc("POST /api/runs/preflight", s.handlePreflight)
	m.HandleFunc("POST /api/runs/start", s.handleRunStart)
	m.HandleFunc("POST /api/runs/stop", s.handleRunStop)
	m.HandleFunc("GET /api/dataprep/log", s.handleDataprepLog)
	m.HandleFunc("GET /api/batches", s.handleBatches)
	m.HandleFunc("POST /api/dataprep/start", s.handleDataprepStart)
	m.HandleFunc("GET /api/dataprep/status", s.handleDataprepStatus)
	m.HandleFunc("GET /api/prom/", s.handleProm)
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) { s.mux.ServeHTTP(w, r) }

// ---- handlers ----

func (s *Server) handleProfiles(w http.ResponseWriter, r *http.Request) {
	list, err := s.ex.ListProfiles()
	if err != nil {
		writeErr(w, 500, err)
		return
	}
	writeJSON(w, 200, list)
}

func (s *Server) handleRuns(w http.ResponseWriter, r *http.Request) {
	list, err := s.ex.ListRuns()
	if err != nil {
		writeErr(w, 500, err)
		return
	}
	writeJSON(w, 200, list)
}

func (s *Server) handleRunDetail(w http.ResponseWriter, r *http.Request) {
	d, err := s.ex.RunDetail(r.PathValue("id"))
	if err != nil {
		writeErr(w, 400, err)
		return
	}
	writeJSON(w, 200, d)
}

func (s *Server) handlePreflight(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Profile string `json:"profile"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, 400, err)
		return
	}
	res, err := s.ex.Preflight(req.Profile)
	if err != nil {
		writeErr(w, 400, err)
		return
	}
	writeJSON(w, 200, res)
}

func (s *Server) handleRunStart(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Profile string `json:"profile"`
		RunID   string `json:"runId"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, 400, err)
		return
	}
	pid, err := s.ex.StartRun(req.Profile, req.RunID)
	if err != nil {
		writeErr(w, 409, err)
		return
	}
	writeJSON(w, 200, map[string]any{"pid": pid, "runId": req.RunID})
}

func (s *Server) handleRunStop(w http.ResponseWriter, r *http.Request) {
	var req struct {
		RunID string `json:"runId"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, 400, err)
		return
	}
	out, err := s.ex.StopRun(req.RunID)
	if err != nil {
		writeJSON(w, 409, map[string]any{"error": err.Error(), "output": out})
		return
	}
	writeJSON(w, 200, map[string]string{"output": out})
}

func (s *Server) handleRunLog(w http.ResponseWriter, r *http.Request) {
	runID := r.URL.Query().Get("runId")
	maxB, _ := strconv.ParseInt(r.URL.Query().Get("maxBytes"), 10, 64)
	if maxB <= 0 || maxB > 1<<20 {
		maxB = 64 << 10
	}
	data, err := s.ex.RunLog(runID, maxB)
	if err != nil {
		writeErr(w, 400, err)
		return
	}
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	_, _ = w.Write(data)
}

func (s *Server) handleDataprepLog(w http.ResponseWriter, r *http.Request) {
	maxB, _ := strconv.ParseInt(r.URL.Query().Get("maxBytes"), 10, 64)
	if maxB <= 0 || maxB > 1<<20 {
		maxB = 64 << 10
	}
	data, err := s.ex.DataprepLog(maxB)
	if err != nil {
		writeErr(w, 400, err)
		return
	}
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	_, _ = w.Write(data)
}

func (s *Server) handleBatches(w http.ResponseWriter, r *http.Request) {
	list, err := s.ex.ListBatches(s.cfg.BatchRoots)
	if err != nil {
		writeErr(w, 500, err)
		return
	}
	writeJSON(w, 200, list)
}

func (s *Server) handleDataprepStart(w http.ResponseWriter, r *http.Request) {
	var req struct {
		DataprepRequest
		InputPath string `json:"inputPath"` // 二选一：给 inputPath 直接跑；给参数先生成
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, 400, err)
		return
	}
	inputPath := req.InputPath
	if inputPath == "" {
		p, err := s.ex.GenerateDataprepInput(req.DataprepRequest)
		if err != nil {
			writeErr(w, 400, err)
			return
		}
		inputPath = p
	}
	pid, err := s.ex.StartDataprep(inputPath)
	if err != nil {
		writeJSON(w, 409, map[string]any{"error": err.Error(), "inputPath": inputPath})
		return
	}
	writeJSON(w, 200, map[string]any{"pid": pid, "inputPath": inputPath})
}

func (s *Server) handleDataprepStatus(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, 200, s.ex.DataprepStatus())
}

// handleProm Prometheus 只读反代：/api/prom/query?query=... / /api/prom/query_range?...
// PromURL 需带 /api/v1 后缀（如 http://127.0.0.1:19090/api/v1），本 handler 把
// /api/prom/* 映射到 <PromURL>/*。注意：不能用 NewSingleHostReverseProxy 的默认
// Director——它会把 target.Path 当前缀拼进请求路径，得到 /api/v1/query/query 这类
// 错误上游路径（Prometheus 404，驾驶舱整页无数据）。自定义 Director 直接采用
// target（已含完整路径与查询串）。
func (s *Server) handleProm(w http.ResponseWriter, r *http.Request) {
	target, err := url.Parse(s.cfg.PromURL + r.URL.Path[len("/api/prom"):])
	if err != nil {
		writeErr(w, 400, err)
		return
	}
	target.RawQuery = r.URL.RawQuery
	proxy := httputil.NewSingleHostReverseProxy(target)
	proxy.Director = func(req *http.Request) {
		req.URL.Scheme = target.Scheme
		req.URL.Host = target.Host
		req.URL.Path = target.Path
		req.URL.RawQuery = target.RawQuery
		req.Host = target.Host
	}
	proxy.ErrorHandler = func(w http.ResponseWriter, r *http.Request, err error) {
		log.Printf("prom 反代失败: %v", err)
		writeErr(w, 502, err)
	}
	proxy.ServeHTTP(w, r)
}
