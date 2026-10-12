package internal

import (
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
)

// 登录响应解析 + JWT userId 解析（执行单 §6 必测项）
// 用 httptest 模拟 im-auth：断言 form 字段（username/password/device_type）与成功/失败分支。

func TestLoginAgainstFakeAuthServer(t *testing.T) {
	var gotForm url.Values
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/im-auth/oauth/token" {
			t.Errorf("请求路径不符: %s", r.URL.Path)
		}
		if err := r.ParseForm(); err != nil {
			t.Errorf("解析 form 失败: %v", err)
		}
		gotForm = r.PostForm
		// 真实响应结构：WebBaseResponse{code=1, msg, data:{token,...}}
		resp := map[string]interface{}{
			"code": 1,
			"msg":  "响应成功",
			"data": map[string]interface{}{
				"token":        fakeJwt(t, 1966369607918948352),
				"refreshToken": "r",
				"tokenHead":    "Bearer ",
				"expiresIn":    7200,
			},
		}
		_ = json.NewEncoder(w).Encode(resp)
	}))
	defer srv.Close()

	lc := &LoginClient{HTTP: srv.Client(), AuthBase: srv.URL, DeviceType: "1"}
	lr, err := lc.Login("user1", "pass1")
	if err != nil {
		t.Fatal(err)
	}
	// 断言登录契约的 form 字段
	if gotForm.Get("username") != "user1" || gotForm.Get("password") != "pass1" || gotForm.Get("device_type") != "1" {
		t.Fatalf("form 字段不符: %v", gotForm)
	}
	if lr.UID != 1966369607918948352 {
		t.Fatalf("uid 应从 JWT id claim 解析，得到 %d", lr.UID)
	}
	if !strings.HasPrefix(lr.Token, "ey") {
		t.Fatalf("token 异常: %s", lr.Token[:8])
	}
}

func TestLoginRejectedByCode(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"code":0,"msg":"用户名或密码错误","data":null}`))
	}))
	defer srv.Close()
	lc := &LoginClient{HTTP: srv.Client(), AuthBase: srv.URL, DeviceType: "1"}
	if _, err := lc.Login("u", "p"); err == nil || !strings.Contains(err.Error(), "登录被拒绝") {
		t.Fatalf("code=0 应报登录被拒绝: %v", err)
	}
}

func TestLoginNon200(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusBadGateway)
	}))
	defer srv.Close()
	lc := &LoginClient{HTTP: srv.Client(), AuthBase: srv.URL, DeviceType: "1"}
	if _, err := lc.Login("u", "p"); err == nil || !strings.Contains(err.Error(), "非 200") {
		t.Fatalf("非 200 应报错: %v", err)
	}
}

func TestLoginSuccessCodeWithoutToken(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"code":1,"data":{}}`))
	}))
	defer srv.Close()
	lc := &LoginClient{HTTP: srv.Client(), AuthBase: srv.URL, DeviceType: "1"}
	if _, err := lc.Login("u", "p"); err == nil {
		t.Fatal("code=1 但无 token 应报错")
	}
}

func fakeJwt(t *testing.T, uid int64) string {
	t.Helper()
	payload, _ := json.Marshal(map[string]interface{}{
		"user_name":   "x",
		"device_type": 1,
		"id":          uid,
	})
	b64 := base64.RawURLEncoding.EncodeToString(payload)
	return "eyJhbGciOiJSUzI1NiJ9." + b64 + ".sig-part"
}

func TestParseUserIdFromJwt(t *testing.T) {
	uid, err := ParseUserIdFromJwt(fakeJwt(t, 1988484031183061064))
	if err != nil {
		t.Fatal(err)
	}
	if uid != 1988484031183061064 {
		t.Fatalf("uid 解析不符: %d", uid)
	}
	// 带 Bearer 前缀（tokenHead）
	if _, err := ParseUserIdFromJwt("Bearer " + fakeJwt(t, 1)); err != nil {
		t.Fatalf("Bearer 前缀应兼容: %v", err)
	}
	// 字符串形式的 id claim
	payload := base64.RawURLEncoding.EncodeToString([]byte(`{"id":"123456789012345678"}`))
	if uid, err := ParseUserIdFromJwt("h." + payload + ".s"); err != nil || uid != 123456789012345678 {
		t.Fatalf("字符串 id 应解析成功: uid=%d err=%v", uid, err)
	}
}

func TestParseUserIdFromJwtRejects(t *testing.T) {
	noId := base64.RawURLEncoding.EncodeToString([]byte(`{"user_name":"x"}`))
	if _, err := ParseUserIdFromJwt("h."+noId+".s"); err == nil {
		t.Fatal("缺 id claim 应报错")
	}
	if _, err := ParseUserIdFromJwt("not-a-jwt"); err == nil {
		t.Fatal("非 JWT 应报错")
	}
	if _, err := ParseUserIdFromJwt(""); err == nil {
		t.Fatal("空 token 应报错")
	}
}
