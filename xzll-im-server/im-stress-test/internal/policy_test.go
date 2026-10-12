package internal

import (
	"strings"
	"testing"
)

// 目标白名单 / 连接数上限 / 登录入口白名单（执行单 §6 必测项）
func TestPolicyAllowsWhitelistedTargets(t *testing.T) {
	if err := ValidatePolicy([]string{"127.0.0.1:10001"}, 100, "http://127.0.0.1:8090"); err != nil {
		t.Fatalf("131:10001 应在白名单: %v", err)
	}
	if err := ValidatePolicy([]string{"127.0.0.1:8090"}, 1, "http://127.0.0.1:8090"); err != nil {
		t.Fatalf("101:8090 应在白名单: %v", err)
	}
	if err := ValidatePolicy([]string{"127.0.0.1:10001"}, 1, "http://127.0.0.1:8090"); err != nil {
		t.Fatalf("132:10001 应在白名单: %v", err)
	}
	if err := ValidatePolicy([]string{"127.0.0.1:10001"}, 1, "http://127.0.0.1:8090"); err != nil {
		t.Fatalf("200:10001 应在白名单（第三实例）: %v", err)
	}
	if err := ValidatePolicy([]string{"127.0.0.1:10001", "127.0.0.1:8090"}, 50, "http://127.0.0.1:8090"); err != nil {
		t.Fatalf("白名单组合应放行: %v", err)
	}
}

func TestPolicyRejectsNonWhitelistedTargets(t *testing.T) {
	cases := [][]string{
		{"127.0.0.1:80"},        // 历史公网 IP（旧 Scala 默认值）
		{"127.0.0.1:10001"}, // 历史内网环境
		{"127.0.0.1:10000"},    // 白名单主机但端口不符
		{"127.0.0.1:10001", "1.2.3.4:80"}, // 混入非白名单目标
	}
	for _, targets := range cases {
		if err := ValidatePolicy(targets, 10, "http://127.0.0.1:8090"); err == nil {
			t.Fatalf("目标 %v 应被拒绝", targets)
		}
	}
}

func TestPolicyMaxConnections(t *testing.T) {
	if err := ValidatePolicy([]string{"127.0.0.1:10001"}, 100, "http://127.0.0.1:8090"); err != nil {
		t.Fatalf("100 应放行: %v", err)
	}
	if err := ValidatePolicy([]string{"127.0.0.1:10001"}, 10000, "http://127.0.0.1:8090"); err != nil {
		t.Fatalf("10000 应放行（C1 万连接档，作者批准）: %v", err)
	}
	if err := ValidatePolicy([]string{"127.0.0.1:10001"}, 100000, "http://127.0.0.1:8090"); err != nil {
		t.Fatalf("100000 应放行（十万连接档，作者批准 2026-09-09）: %v", err)
	}
	err := ValidatePolicy([]string{"127.0.0.1:10001"}, 100001, "http://127.0.0.1:8090")
	if err == nil || !strings.Contains(err.Error(), "100000") {
		t.Fatalf("100001 应被拒绝且说明上限 100000: %v", err)
	}
	if err := ValidatePolicy([]string{"127.0.0.1:10001"}, 0, "http://127.0.0.1:8090"); err == nil {
		t.Fatal("0 应被拒绝")
	}
}

func TestPolicyAuthBaseWhitelist(t *testing.T) {
	if err := ValidatePolicy([]string{"127.0.0.1:10001"}, 10, "http://evil.example.com:8090"); err == nil {
		t.Fatal("非白名单登录入口应被拒绝（凭据防线）")
	}
	if err := ValidatePolicy([]string{"127.0.0.1:10001"}, 10, ""); err == nil {
		t.Fatal("空登录入口应被拒绝")
	}
}
