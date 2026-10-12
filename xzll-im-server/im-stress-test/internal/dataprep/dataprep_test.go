package dataprep

import (
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
)

// httptest 全链路假业务服务（pressure-test-data-api-v1）：
// 模拟 网关(前缀路由) + im-auth(注册/登录) + im-business(好友/群)。
// 只记录非秘密事实（header 是否含密钥、路径、UID 集合），用于断言凭据卫生。

type friendReq struct {
	RequestID  string
	FromUserID string
	ToUserID   string
	Status     int // 0 待处理 1 已同意
}

type fakeGroup struct {
	GroupID string
	Name    string
	Owner   string
	Members []string // 含群主
}

type fakeBiz struct {
	mu sync.Mutex

	// 注册/登录
	registered   map[string]string // username -> password（模拟服务端存储）
	uids         map[string]string // username -> business userId
	registerHits int
	loginHits    int

	// 好友
	requests  []*friendReq
	reqSeq    int
	friendsOf map[string]map[string]bool

	droppedNoStore bool

	// 群
	groups      map[string]*fakeGroup
	groupSeq    int
	createHits  int
	droppedGrp  string // 已落库但响应丢失的 groupId
	dropGroup   bool   // 下次建群：落库但断连
	dropUser    string // 下次注册该用户：落库但断连
	droppedUser bool

	// 注入
	registerCode      int               // 非 0：注册业务失败码
	registerMsg       string
	redirectReg       bool              // 注册返回 302 到 evil host
	redirectTo        string            // 重定向目标（受控计数）
	dropNoStore       string            // 该用户名：断连且不落库（登录核实必失败 → 覆盖重试注册分支）
	loginTransportFor string            // 该用户名登录：断连（网络失败，不可当作明确不存在）
	wrongMembers      bool              // 群成员查询返回错误集合
	evilHits          int               // evil host 收到的请求数
	uidFor            map[string]string // 该用户名：注册时强制返回指定 UID（测试 UID 唯一性校验）

	regHitsByUser map[string]int // 每用户注册命中数

	// 凭据卫生观测
	keyHeaderOn        map[string][]string // path -> X-Pressure-Test-Key 出现次数
	authOn             map[string]int      // path -> Authorization 出现次数
	wrongPathHits      int                 // 网关收到注册路径的次数（应为 0）
	authSrvForeignHits int                 // 注册源收到非注册请求的次数（应为 0）
}

func newFakeBiz() *fakeBiz {
	return &fakeBiz{
		regHitsByUser: map[string]int{},
		registered:    map[string]string{},
		uids:          map[string]string{},
		friendsOf:     map[string]map[string]bool{},
		groups:        map[string]*fakeGroup{},
		keyHeaderOn:   map[string][]string{},
		authOn:        map[string]int{},
		uidFor:        map[string]string{},
	}
}

func (f *fakeBiz) uidSeq() string { return fmt.Sprintf("3402552%03d", len(f.uids)+1) }

// setLoginTransport handler 外变更用带锁 setter（handler 内直接字段读）。
func (f *fakeBiz) setLoginTransport(u string) { f.mu.Lock(); f.loginTransportFor = u; f.mu.Unlock() }

// reg/creates/logins 计数器带锁读取（劫持连接的 handler goroutine 可能仍在写）。
func (f *fakeBiz) reg() int     { f.mu.Lock(); defer f.mu.Unlock(); return f.registerHits }
func (f *fakeBiz) creates() int { f.mu.Lock(); defer f.mu.Unlock(); return f.createHits }
func (f *fakeBiz) logins() int  { f.mu.Lock(); defer f.mu.Unlock(); return f.loginHits }

// regOf 带锁读取单用户注册命中数。
func (f *fakeBiz) regOf(user string) int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.regHitsByUser[user]
}

func (f *fakeBiz) handler() http.Handler { // 注意：dataprep fake；internal 包的 fakeCluster 在 runner_test.go
	mux := http.NewServeMux()
	// 注册（im-auth 专用入口）：同一逻辑挂两个路径——网关前缀路径（工具不得调用，
	// 调用即计入 wrongPathHits）与注册源直连路径
	registerFn := func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		// 计数后重建可重读 body（保留原始字节供下游解码）
		raw, _ := io.ReadAll(io.LimitReader(r.Body, 1<<20))
		_ = r.Body.Close()
		var probeBody struct{ Username string }
		_ = json.Unmarshal(raw, &probeBody)
		f.regHitsByUser[probeBody.Username]++
		r.Body = io.NopCloser(strings.NewReader(string(raw)))
		f.keyHeaderOn["register"] = append(f.keyHeaderOn["register"], r.Header.Get("X-Pressure-Test-Key"))
		if f.redirectReg {
			http.Redirect(w, r, f.redirectTo, http.StatusFound)
			return
		}
		var body struct{ Username, Password, Phone string }
		_ = json.NewDecoder(r.Body).Decode(&body)
		if f.dropNoStore == body.Username && !f.droppedNoStore {
			f.droppedNoStore = true
			f.registerHits++
			if hj, ok := w.(http.Hijacker); ok {
				c, buf, _ := hj.Hijack()
				buf.WriteString("HTTP/1.1 200 OK\r\nContent-Length: 5000\r\n\r\n")
				c.Close()
			}
			return
		}
		if f.dropUser == body.Username && !f.droppedUser {
			f.registered[body.Username] = body.Password
			f.uids[body.Username] = f.uidSeq()
			f.droppedUser = true
			f.registerHits++
			if hj, ok := w.(http.Hijacker); ok {
				c, buf, _ := hj.Hijack()
				buf.WriteString("HTTP/1.1 200 OK\r\nContent-Length: 5000\r\n\r\n") // 宣称大响应后断连
				c.Close()
			}
			return
		}
		f.registerHits++
		if f.registerCode != 0 {
			writeEnv(w, f.registerCode, f.registerMsg, nil)
			return
		}
		if _, ok := f.registered[body.Username]; ok {
			writeEnv(w, -200, "创建失败：用户已存在", nil)
			return
		}
		f.registered[body.Username] = body.Password
		if v, ok := f.uidFor[body.Username]; ok {
			f.uids[body.Username] = v // 测试注入：模拟服务端 UID 冲突
		} else {
			f.uids[body.Username] = f.uidSeq()
		}
		writeEnv(w, 1, "响应成功", map[string]string{"userId": f.uids[body.Username], "username": body.Username})
	}
	mux.HandleFunc("/im-auth/internal/test-data/users", registerFn)
	mux.HandleFunc("/internal/test-data/users", registerFn)
	// 登录
	mux.HandleFunc("/im-auth/oauth/token", func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		f.loginHits++
		_ = r.ParseForm()
		u, p := r.Form.Get("username"), r.Form.Get("password")
		if f.loginTransportFor == u { // handler 已持有 f.mu：直接字段读（不自死锁）
			if hj, ok := w.(http.Hijacker); ok {
				c, buf, _ := hj.Hijack()
				buf.WriteString("HTTP/1.1 200 OK\r\nContent-Length: 5000\r\n\r\n")
				c.Close()
			}
			return
		}
		if stored, ok := f.registered[u]; !ok || stored != p {
			writeEnv(w, -200, "登录被拒绝 code=1 msg=账号或密码不正确", nil)
			return
		}
		writeEnv(w, 1, "响应成功", map[string]any{
			"token": makeJWT(f.uids[u]), "tokenHead": "Bearer ", "expiresIn": 3600,
		})
	})
	// 好友
	mux.HandleFunc("/im-business/api/friend/request/send", func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		noteAuth(f, r)
		from := bearerUID(r)
		var body struct{ ToUserID string }
		_ = json.NewDecoder(r.Body).Decode(&body)
		for _, rq := range f.requests {
			if rq.FromUserID == from && rq.ToUserID == body.ToUserID && rq.Status == 0 {
				writeEnv(w, -200, "已有待处理申请", nil)
				return
			}
		}
		f.reqSeq++
		reqID := fmt.Sprintf("req-%d", f.reqSeq)
		f.requests = append(f.requests, &friendReq{
			RequestID: reqID, FromUserID: from, ToUserID: body.ToUserID, Status: 0,
		})
		// 真实契约：returnResultSuccess(requestId) 选中 String msg 重载 → data=null
		writeEnv(w, 1, reqID, nil)
	})
	mux.HandleFunc("/im-business/api/friend/request/handle", func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		noteAuth(f, r)
		_ = bearerUID(r) // 处理人 = token 用户
		var body struct {
			RequestID    string
			HandleResult int
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		for _, rq := range f.requests {
			if rq.RequestID == body.RequestID {
				if body.HandleResult == 1 {
					rq.Status = 1
					addFriend(f, rq.FromUserID, rq.ToUserID)
				}
				writeEnv(w, 1, "响应成功", true)
				return
			}
		}
		writeEnv(w, -200, "申请不存在", nil)
	})
	mux.HandleFunc("/im-business/api/friend/request/list", func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		noteAuth(f, r)
		me := bearerUID(r)
		out := []map[string]any{}
		for _, rq := range f.requests {
			if rq.ToUserID == me {
				out = append(out, map[string]any{
					"requestId": rq.RequestID, "fromUserId": rq.FromUserID, "status": rq.Status,
				})
			}
		}
		writeEnv(w, 1, "响应成功", out)
	})
	mux.HandleFunc("/im-business/api/friend/list", func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		noteAuth(f, r)
		me := bearerUID(r)
		out := []map[string]any{}
		for fid := range f.friendsOf[me] {
			out = append(out, map[string]any{"friendId": fid})
		}
		writeEnv(w, 1, "响应成功", out)
	})
	// 群
	mux.HandleFunc("/im-business/api/group/create", func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		noteAuth(f, r)
		owner := bearerUID(r)
		var body struct {
			GroupName string   `json:"groupName"`
			MemberIDs []string `json:"memberIds"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		f.createHits++
		f.groupSeq++
		g := &fakeGroup{
			GroupID: fmt.Sprintf("900000000%d", f.groupSeq), Name: body.GroupName, Owner: owner,
		}
		g.Members = append([]string{owner}, body.MemberIDs...) // 服务端自动加入群主
		f.groups[g.GroupID] = g
		if f.dropGroup {
			f.droppedGrp = g.GroupID
			f.dropGroup = false
			if hj, ok := w.(http.Hijacker); ok {
				c, buf, _ := hj.Hijack()
				buf.WriteString("HTTP/1.1 200 OK\r\nContent-Length: 5000\r\n\r\n")
				c.Close()
			}
			return
		}
		writeEnv(w, 1, "响应成功", g.GroupID)
	})
	mux.HandleFunc("/im-business/api/group/list", func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		noteAuth(f, r)
		me := bearerUID(r)
		out := []map[string]any{}
		for _, g := range f.groups {
			if containsUID(g.Members, me) {
				out = append(out, map[string]any{"groupId": g.GroupID, "groupName": g.Name, "ownerId": g.Owner})
			}
		}
		writeEnv(w, 1, "响应成功", out)
	})
	mux.HandleFunc("/im-business/api/group/members/", func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		noteAuth(f, r)
		gid := strings.TrimPrefix(r.URL.Path, "/im-business/api/group/members/")
		g, ok := f.groups[gid]
		if !ok {
			writeEnv(w, -200, "群不存在", nil)
			return
		}
		members := g.Members
		if f.wrongMembers {
			members = append(append([]string(nil), members...), "999999") // 错误集合：多一人
		}
		out := []map[string]any{}
		for _, m := range members {
			role := 3
			if m == g.Owner {
				role = 1
			}
			out = append(out, map[string]any{"userId": m, "memberRole": role})
		}
		writeEnv(w, 1, "响应成功", out)
	})
	return mux
}

// startFake 启动假业务链路；返回 (端点, fake, 清理)。
func startFake(t *testing.T) (string, *fakeBiz) {
	t.Helper()
	f := newFakeBiz()
	srv := httptest.NewServer(f.handler())
	t.Cleanup(srv.Close)
	return srv.URL, f
}

// startDualFake 双源：authSrv 只挂注册入口，gwSrv 挂登录/好友/群
// （验证注册不误打网关、密钥只发注册源）。
func startDualFake(t *testing.T) (gwURL, authURL string, f *fakeBiz) {
	t.Helper()
	f = newFakeBiz()
	full := f.handler()
	gwSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if strings.HasPrefix(r.URL.Path, "/im-auth/internal/test-data/users") {
			f.mu.Lock()
			f.wrongPathHits++
			f.mu.Unlock()
		}
		full.ServeHTTP(w, r)
	}))
	authSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/internal/test-data/users" {
			full.ServeHTTP(w, r)
			return
		}
		f.mu.Lock()
		f.authSrvForeignHits++
		f.mu.Unlock()
		http.NotFound(w, r)
	}))
	t.Cleanup(func() { gwSrv.Close(); authSrv.Close() })
	return gwSrv.URL, authSrv.URL, f
}

func writeEnv(w http.ResponseWriter, code int, msg string, data any) {
	w.Header().Set("Content-Type", "application/json")
	env := map[string]any{"code": code, "msg": msg}
	if data != nil {
		env["data"] = data
	}
	_ = json.NewEncoder(w).Encode(env)
}

func noteAuth(f *fakeBiz, r *http.Request) {
	if k := r.Header.Get("X-Pressure-Test-Key"); k != "" {
		f.keyHeaderOn["business"] = append(f.keyHeaderOn["business"], k)
	}
	if r.Header.Get("Authorization") != "" {
		f.authOn[r.URL.Path]++
	}
}

func bearerUID(r *http.Request) string {
	auth := r.Header.Get("Authorization")
	token := strings.TrimPrefix(auth, "Bearer ")
	uid, _ := jwtUserID(token)
	return uid
}

func addFriend(f *fakeBiz, a, b string) {
	if f.friendsOf[a] == nil {
		f.friendsOf[a] = map[string]bool{}
	}
	if f.friendsOf[b] == nil {
		f.friendsOf[b] = map[string]bool{}
	}
	f.friendsOf[a][b] = true
	f.friendsOf[b][a] = true
}

func containsUID(list []string, s string) bool {
	for _, v := range list {
		if v == s {
			return true
		}
	}
	return false
}

// makeJWT 构造含 id claim 的 JWT 形状 token（header.payload.signature）。
func makeJWT(uid string) string {
	payload, _ := json.Marshal(map[string]any{"id": uid, "user_name": "x"})
	return "hdr." + base64.RawURLEncoding.EncodeToString(payload) + ".sig"
}

// ---- 测试夹具 ----
