package dataprep

import (
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// ProductionHosts 允许的既有测试主机（任务卡：101/131/132/200，解析 host 精确匹配）。
var ProductionHosts = []string{"192.168.1.101", "192.168.1.131", "192.168.1.132", "192.168.1.200"}

// 网关服务前缀（nginx 8090 → gateway → 服务；见 design.md §3）。
const (
	AuthPrefix     = "/im-auth"
	BusinessPrefix = "/im-business"
	registerPath   = "/internal/test-data/users" // 直连注册源 origin（不带网关前缀）
	loginPath      = AuthPrefix + "/oauth/token"
	friendSend     = BusinessPrefix + "/api/friend/request/send"
	friendHandle   = BusinessPrefix + "/api/friend/request/handle"
	friendList     = BusinessPrefix + "/api/friend/list"
	friendReqList  = BusinessPrefix + "/api/friend/request/list"
	groupCreate    = BusinessPrefix + "/api/group/create"
	groupMembers   = BusinessPrefix + "/api/group/members/"
	groupList      = BusinessPrefix + "/api/group/list"
)

// ValidateEndpoint 校验端点：显式 http(s) URL，host 必须在允许集合内（精确匹配，
// 不做字符串前缀放行）。
func ValidateEndpoint(raw string, allowed []string) error {
	u, err := url.Parse(raw)
	if err != nil {
		return &PolicyError{Reason: fmt.Sprintf("endpoint 解析失败: %v", err)}
	}
	if u.Scheme != "http" && u.Scheme != "https" {
		return &PolicyError{Reason: fmt.Sprintf("endpoint scheme 必须 http/https，得到 %q", u.Scheme)}
	}
	if u.Host == "" {
		return &PolicyError{Reason: "endpoint 缺少 host"}
	}
	if u.User != nil {
		return &PolicyError{Reason: "endpoint 不得携带 userinfo（凭据只经环境变量/请求体）"}
	}
	host := u.Hostname()
	for _, a := range allowed {
		if host == a {
			return nil
		}
	}
	return &PolicyError{Reason: fmt.Sprintf("endpoint host %q 不在压测白名单内（允许：%v）", host, allowed)}
}

// APIError 服务调用失败（Kind 区分传输层/HTTP 层/业务层；正文不含请求凭据）。
type APIError struct {
	Kind    string // "transport" / "http" / "business"
	Path    string
	Status  int
	BizCode int
	Msg     string
}

func (e *APIError) Error() string {
	switch e.Kind {
	case "transport":
		return fmt.Sprintf("请求失败（传输层）: %s: %v", e.Path, e.Msg)
	case "http":
		return fmt.Sprintf("请求失败（HTTP %d）: %s", e.Status, e.Path)
	default:
		return fmt.Sprintf("业务失败 code=%d: %s（%s）", e.BizCode, e.Msg, e.Path)
	}
}

// IsTransport 传输层失败（响应丢失，可能服务端已生效——续接凭查询核实）。
func IsTransport(err error) bool {
	ae, ok := err.(*APIError)
	return ok && ae.Kind == "transport"
}

// IsBusiness 业务层失败（服务端明确拒绝）。
func IsBusiness(err error) bool {
	ae, ok := err.(*APIError)
	return ok && ae.Kind == "business"
}

// BusinessMsg 业务失败消息（判定"用户已存在"等）。
func BusinessMsg(err error) string {
	if ae, ok := err.(*APIError); ok && ae.Kind == "business" {
		return ae.Msg
	}
	return ""
}

type envelope struct {
	Code int             `json:"code"`
	Msg  string          `json:"msg"`
	Data json.RawMessage `json:"data"`
}

// Client HTTP 准备客户端。双源：gateway base（登录/好友/群）与注册专用 auth 源。
// 注册密钥仅由 Register 发往注册源（业务方法签名不接触密钥，类型层面防跨源泄漏）；
// 客户端拒绝重定向（密钥与凭据不随重定向外发）。
type Client struct {
	hc           *http.Client
	base         string // 网关 base（/im-auth/... /im-business/...）
	registerBase string // 注册专用源（origin + /internal/test-data/users）
	registerKey  string // 环境注入的注册专用密钥
}

// NewClient 构建客户端；两个端点都必须过白名单校验。
func NewClient(endpoint, registerEndpoint, registerKey string, allowed []string) (*Client, error) {
	if err := ValidateEndpoint(endpoint, allowed); err != nil {
		return nil, err
	}
	if err := ValidateEndpoint(registerEndpoint, allowed); err != nil {
		return nil, fmt.Errorf("注册源不合法: %w", err)
	}
	return &Client{
		hc: &http.Client{
			Timeout: 15 * time.Second, // 有限超时
			CheckRedirect: func(req *http.Request, via []*http.Request) error {
				return fmt.Errorf("拒绝重定向（密钥与凭据只允许发往显式指定端点）")
			},
		},
		base:         strings.TrimSuffix(endpoint, "/"),
		registerBase: strings.TrimSuffix(registerEndpoint, "/"),
		registerKey:  registerKey,
	}, nil
}

// do 对网关 base 的路径执行 JSON 调用（无密钥）。
func (c *Client) do(method, path string, body any, token string, out any) error {
	return c.doTo(method, c.base+path, body, token, false, out)
}

// doTo 对完整 URL 执行一次 JSON 调用：先查 HTTP 状态，再查业务 code。
// withKey=true 才携带注册专用密钥头（仅注册路径）。
func (c *Client) doTo(method, fullURL string, body any, token string, withKey bool, out any) error {
	path := fullURL
	var reader io.Reader
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			return fmt.Errorf("请求编码失败: %w", err)
		}
		reader = strings.NewReader(string(b))
	}
	req, err := http.NewRequest(method, fullURL, reader)
	if err != nil {
		return &APIError{Kind: "transport", Path: path, Msg: err.Error()}
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if token != "" {
		req.Header.Set("Authorization", token) // 真实 Bearer；不伪造 X-User-Id
	}
	if withKey {
		req.Header.Set("X-Pressure-Test-Key", c.registerKey) // 仅注册源
	}
	resp, err := c.hc.Do(req)
	if err != nil {
		return &APIError{Kind: "transport", Path: path, Msg: err.Error()}
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return &APIError{Kind: "transport", Path: path, Msg: err.Error()}
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return &APIError{Kind: "http", Path: path, Status: resp.StatusCode}
	}
	var env envelope
	if err := json.Unmarshal(data, &env); err != nil {
		return &APIError{Kind: "transport", Path: path, Msg: "响应非 JSON（可能截断）: " + err.Error()}
	}
	if env.Code != 1 {
		return &APIError{Kind: "business", Path: path, BizCode: env.Code, Msg: env.Msg}
	}
	if out != nil && len(env.Data) > 0 {
		if err := json.Unmarshal(env.Data, out); err != nil {
			return &APIError{Kind: "transport", Path: path, Msg: "data 解析失败: " + err.Error()}
		}
	}
	return nil
}

// ---- 注册与登录 ----

type registerData struct {
	UserID   string `json:"userId"`
	Username string `json:"username"`
}

// Register 经注册专用源创建一个用户，返回 business userId。
// 请求 URL = registerEndpoint origin + /internal/test-data/users（不带网关前缀）；
// 专用密钥只随本请求发往注册源。
func (c *Client) Register(username, password, phone string) (string, error) {
	var d registerData
	err := c.doTo(http.MethodPost, c.registerBase+registerPath, map[string]string{
		"username": username, "password": password, "phone": phone,
	}, "", true, &d)
	if err != nil {
		return "", err
	}
	return d.UserID, nil
}

type loginData struct {
	Token     string `json:"token"`
	TokenHead string `json:"tokenHead"`
	ExpiresIn int    `json:"expiresIn"`
}

// Login 真实登录；返回 (bearerToken, businessUserID)。businessUserID 取自 JWT
// payload 的 id claim（与服务端 TokenUtils 同源），不是数据库自增 id。
func (c *Client) Login(username, password string) (string, string, error) {
	form := url.Values{}
	form.Set("username", username)
	form.Set("password", password)
	form.Set("device_type", "1")
	req, err := http.NewRequest(http.MethodPost, c.base+loginPath, strings.NewReader(form.Encode()))
	if err != nil {
		return "", "", &APIError{Kind: "transport", Path: loginPath, Msg: err.Error()}
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	resp, err := c.hc.Do(req)
	if err != nil {
		return "", "", &APIError{Kind: "transport", Path: loginPath, Msg: err.Error()}
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return "", "", &APIError{Kind: "transport", Path: loginPath, Msg: err.Error()}
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return "", "", &APIError{Kind: "http", Path: loginPath, Status: resp.StatusCode}
	}
	var env envelope
	if err := json.Unmarshal(data, &env); err != nil {
		return "", "", &APIError{Kind: "transport", Path: loginPath, Msg: "响应非 JSON: " + err.Error()}
	}
	if env.Code != 1 {
		return "", "", &APIError{Kind: "business", Path: loginPath, BizCode: env.Code, Msg: env.Msg}
	}
	var ld loginData
	if err := json.Unmarshal(env.Data, &ld); err != nil || ld.Token == "" {
		return "", "", &APIError{Kind: "transport", Path: loginPath, Msg: "token 缺失或解析失败"}
	}
	uid, err := jwtUserID(ld.Token)
	if err != nil {
		return "", "", &APIError{Kind: "transport", Path: loginPath, Msg: err.Error()}
	}
	return ld.TokenHead + ld.Token, uid, nil
}

// jwtUserID 从 JWT payload 提取 id claim（base64url 第二段；与 internal/auth.go 同源逻辑）。
func jwtUserID(token string) (string, error) {
	real := strings.TrimPrefix(strings.TrimSpace(token), "Bearer ")
	parts := strings.Split(real, ".")
	if len(parts) != 3 {
		return "", fmt.Errorf("token 不是 JWT 形状")
	}
	payload, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil {
		return "", fmt.Errorf("JWT payload 解码失败")
	}
	var claims map[string]any
	if err := json.Unmarshal(payload, &claims); err != nil {
		return "", fmt.Errorf("JWT payload 非 JSON")
	}
	switch v := claims["id"].(type) {
	case float64:
		return fmt.Sprintf("%.0f", v), nil
	case string:
		return v, nil
	default:
		return "", fmt.Errorf("JWT 缺少 id claim")
	}
}

// ---- 好友（普通用户鉴权；fromUserId/userId 由网关从 token 注入，工具不伪造） ----

// SendFriendRequest users[from] 向 users[to] 发好友申请。
// 真实契约：ImFriendController L46 returnResultSuccess(requestId) 选中的是
// String msg 重载 → data=null；requestId 不从 data 取，统一经接收者申请列表核实。
func (c *Client) SendFriendRequest(token, toUserID string) error {
	return c.do(http.MethodPost, friendSend, map[string]string{
		"toUserId": toUserID, "requestMessage": "pressure-test-data",
	}, token, nil)
}

// HandleFriendRequest 同意好友申请（handleResult=1，FriendRequestHandleAO 契约）。
func (c *Client) HandleFriendRequest(token, requestID string) error {
	return c.do(http.MethodPost, friendHandle, map[string]any{
		"requestId": requestID, "handleResult": 1,
	}, token, nil)
}

type friendInfo struct {
	FriendID string `json:"friendId"`
}

// FriendList 好友 UID 列表（FriendInfoVO.friendId 契约）。
func (c *Client) FriendList(token string) ([]string, error) {
	var fs []friendInfo
	if err := c.do(http.MethodPost, friendList, map[string]int{
		"currentPage": 1, "pageSize": 100,
	}, token, &fs); err != nil {
		return nil, err
	}
	ids := make([]string, 0, len(fs))
	for _, f := range fs {
		ids = append(ids, f.FriendID)
	}
	return ids, nil
}

type friendRequestVO struct {
	RequestID  string `json:"requestId"`
	FromUserID string `json:"fromUserId"`
	Status     int    `json:"status"` // 0 待处理
}

// PendingFriendRequestsFrom 返回"我"收到的来自 fromUserID 的全部待处理申请
// （requestId 的唯一核实来源；调用方必须核实唯一性后才可用于 handle）。
func (c *Client) PendingFriendRequestsFrom(token, fromUserID string) ([]string, error) {
	var rs []friendRequestVO
	if err := c.do(http.MethodPost, friendReqList, map[string]int{
		"currentPage": 1, "pageSize": 100,
	}, token, &rs); err != nil {
		return nil, err
	}
	ids := []string{}
	for _, r := range rs {
		if r.FromUserID == fromUserID && r.Status == 0 {
			ids = append(ids, r.RequestID)
		}
	}
	return ids, nil
}

// ---- 群 ----

// CreateGroup 建群：owner 为当前 token 用户（服务端自动加入群主），
// memberIDs 为其余成员（不含群主，避免 11 人群）。返回 groupId。
func (c *Client) CreateGroup(token, name string, memberIDs []string) (string, error) {
	var gid string
	err := c.do(http.MethodPost, groupCreate, map[string]any{
		"groupName": name, "memberIds": memberIDs, "groupType": 1,
	}, token, &gid)
	if err != nil {
		return "", err
	}
	return gid, nil
}

type groupMember struct {
	UserID     string `json:"userId"`
	MemberRole int    `json:"memberRole"` // 1 群主
}

// GroupMembers 群成员 UID 集合（GroupMemberDTO.userId 契约）。
func (c *Client) GroupMembers(token, groupID string) ([]string, error) {
	var ms []groupMember
	if err := c.do(http.MethodGet, groupMembers+groupID, nil, token, &ms); err != nil {
		return nil, err
	}
	ids := make([]string, 0, len(ms))
	for _, m := range ms {
		ids = append(ids, m.UserID)
	}
	return ids, nil
}

type groupInfo struct {
	GroupID   string `json:"groupId"`
	GroupName string `json:"groupName"`
	OwnerID   string `json:"ownerId"`
}

// GroupList 我加入的群列表（续接：按成员集合唯一匹配群）。
func (c *Client) GroupList(token string) ([]groupInfo, error) {
	var gs []groupInfo
	if err := c.do(http.MethodGet, groupList, nil, token, &gs); err != nil {
		return nil, err
	}
	return gs, nil
}
