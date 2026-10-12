package internal

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// 真实登录契约（源码实读 2026-09-04）：
// - POST {AUTH_BASE}/im-auth/oauth/token，form 表单 username/password/device_type（grant_type 等被忽略）；
// - 响应 WebBaseResponse{code=1(成功), msg, data:{token, refreshToken, tokenHead, expiresIn}}——不含 userId；
// - userId 在 JWT payload 的 "id" claim（服务端 TokenUtils.JWT_USER_ID_KEY="id" 同源）。

const loginSuccessCode = 1

// LoginResult 登录产物。Token 不进任何日志。
type LoginResult struct {
	Token string
	UID   int64 // 从 JWT payload "id" 解析
}

// loginResponse 与 im-auth WebBaseResponse<Oauth2TokenDto> 对齐
type loginResponse struct {
	Code int    `json:"code"`
	Msg  string `json:"msg"`
	Data struct {
		Token        string `json:"token"`
		RefreshToken string `json:"refreshToken"`
		TokenHead    string `json:"tokenHead"`
		ExpiresIn    int    `json:"expiresIn"`
	} `json:"data"`
}

// LoginClient 真实登录客户端（http.Client 可注入便于单测）。
type LoginClient struct {
	HTTP       *http.Client
	AuthBase   string // 例 http://192.168.1.101:8090（必须已过白名单校验）
	DeviceType string // "1"=android
}

// Login 执行一次真实登录并解析 token + userId（context.Background；压测运行器用 LoginCtx）。
func (lc *LoginClient) Login(username, password string) (*LoginResult, error) {
	return lc.LoginCtx(context.Background(), username, password)
}

// LoginCtx 登录并解析 token + userId；ctx 取消/超时随请求下发（R07-2：登录可取消）。
// 错误信息不含用户名/密码/token。
func (lc *LoginClient) LoginCtx(ctx context.Context, username, password string) (*LoginResult, error) {
	form := url.Values{}
	form.Set("username", username)
	form.Set("password", password)
	form.Set("device_type", lc.DeviceType)

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, lc.AuthBase+"/im-auth/oauth/token", strings.NewReader(form.Encode()))
	if err != nil {
		return nil, fmt.Errorf("构造登录请求失败: %w", err)
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")

	resp, err := lc.HTTP.Do(req)
	if err != nil {
		return nil, fmt.Errorf("登录请求失败（网络）: %w", err)
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return nil, fmt.Errorf("读取登录响应失败: %w", err)
	}
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("登录 HTTP %d（非 200）", resp.StatusCode)
	}

	token, err := parseLoginResponse(body)
	if err != nil {
		return nil, err
	}

	uid, err := ParseUserIdFromJwt(token)
	if err != nil {
		return nil, fmt.Errorf("JWT 解析失败: %w", err)
	}
	return &LoginResult{Token: token, UID: uid}, nil
}

// parseLoginResponse 解析登录响应；成功码 code=1 且 data.token 非空。
func parseLoginResponse(body []byte) (string, error) {
	var lr loginResponse
	if err := json.Unmarshal(body, &lr); err != nil {
		return "", fmt.Errorf("登录响应非 JSON: %w", err)
	}
	if lr.Code != loginSuccessCode || lr.Data.Token == "" {
		return "", fmt.Errorf("登录被拒绝 code=%d msg=%s", lr.Code, lr.Msg)
	}
	return lr.Data.Token, nil
}

// ParseUserIdFromJwt 解析 JWT payload（base64url 第二段）里的 "id" claim。
// 服务端 AuthHandler/TokenUtils 以该 claim 为准，与握手 URL 的 userId 参数同源。
func ParseUserIdFromJwt(token string) (int64, error) {
	real := strings.TrimPrefix(strings.TrimSpace(token), "Bearer ")
	parts := strings.Split(real, ".")
	if len(parts) != 3 {
		return 0, fmt.Errorf("token 不是 JWT 格式（段数=%d）", len(parts))
	}
	payload, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil {
		return 0, fmt.Errorf("JWT payload base64 解码失败: %w", err)
	}
	var claims map[string]json.RawMessage
	if err := json.Unmarshal(payload, &claims); err != nil {
		return 0, fmt.Errorf("JWT payload JSON 解析失败: %w", err)
	}
	raw, ok := claims["id"]
	if !ok {
		return 0, fmt.Errorf("JWT payload 缺少 id claim")
	}
	var uid int64
	if err := json.Unmarshal(raw, &uid); err != nil {
		// 兼容字符串形式的 id
		var uidStr string
		if err2 := json.Unmarshal(raw, &uidStr); err2 != nil {
			return 0, fmt.Errorf("JWT id claim 非数值: %w", err)
		}
		if _, err3 := fmt.Sscanf(uidStr, "%d", &uid); err3 != nil {
			return 0, fmt.Errorf("JWT id claim 非法: %w", err3)
		}
	}
	return uid, nil
}

// NewDefaultLoginClient 生产用（10s 超时）。
func NewDefaultLoginClient(authBase, deviceType string) *LoginClient {
	return &LoginClient{
		HTTP:       &http.Client{Timeout: 10 * time.Second},
		AuthBase:   strings.TrimSuffix(authBase, "/"),
		DeviceType: deviceType,
	}
}
