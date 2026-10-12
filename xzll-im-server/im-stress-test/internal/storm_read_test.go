package internal

import (
	"os"
	"path/filepath"
	"testing"
)

// T2：风暴参数校验（比例边界、稳态内触发、缺省值注入）。
func TestStormProfileValidation(t *testing.T) {
	dir := t.TempDir()
	write := func(content string) string {
		p := filepath.Join(dir, "p.properties")
		if err := os.WriteFile(p, []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
		return p
	}
	base := "specVersion=1\nscenarioId=m1\nclientModel=delivery-only\n" +
		"target=192.168.1.101:8090\nauthBase=http://192.168.1.101:8090\n" +
		"accountsFile=/tmp/x.csv\nconnections=100\nrampUpPerSec=100\nmessageRatePerSec=500\n" +
		"calibrationRun=true\nsteadySec=120\nmaxRunSec=600\n"

	// 合法：ratio 内、start<steady
	p1 := write(base + "stormRatio=20\nstormStartSec=30\n")
	if _, err := LoadProfile(p1); err != nil {
		t.Fatalf("合法风暴 profile 被拒: %v", err)
	}
	// 缺省值注入
	p2 := write(base + "stormRatio=10\n")
	prof2, err := LoadProfile(p2)
	if err != nil {
		t.Fatalf("缺省档被拒: %v", err)
	}
	if prof2.StormStartSec != 30 || prof2.StormSpreadMs != 5000 || prof2.StormReconnectJitterMs != 2000 || prof2.StormRecoverySec != 90 {
		t.Fatalf("风暴缺省值不符: %+v", prof2)
	}
	// 非法：ratio>100
	p3 := write(base + "stormRatio=101\n")
	if _, err := LoadProfile(p3); err == nil {
		t.Fatal("stormRatio=101 应被拒")
	}
	// 非法：start ≥ steady
	p4 := write(base + "stormRatio=10\nstormStartSec=200\n")
	if _, err := LoadProfile(p4); err == nil {
		t.Fatal("stormStartSec ≥ steady 应被拒")
	}
}

// T1：readRatio 校验与缺省。
func TestReadRatioProfileValidation(t *testing.T) {
	dir := t.TempDir()
	write := func(content string) string {
		p := filepath.Join(dir, "p.properties")
		if err := os.WriteFile(p, []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
		return p
	}
	base := "specVersion=1\nscenarioId=m1\nclientModel=delivery-only\n" +
		"target=192.168.1.101:8090\nauthBase=http://192.168.1.101:8090\n" +
		"accountsFile=/tmp/x.csv\nconnections=100\nrampUpPerSec=100\nmessageRatePerSec=500\n" +
		"calibrationRun=true\nsteadySec=120\nmaxRunSec=600\n"

	p1 := write(base + "readRatio=50\n")
	prof1, err := LoadProfile(p1)
	if err != nil {
		t.Fatalf("readRatio=50 被拒: %v", err)
	}
	if prof1.ReadThrottleCount != 20 || prof1.ReadThrottleMs != 1000 {
		t.Fatalf("节流缺省不符: %d/%d", prof1.ReadThrottleCount, prof1.ReadThrottleMs)
	}
	p2 := write(base + "readRatio=101\n")
	if _, err := LoadProfile(p2); err == nil {
		t.Fatal("readRatio=101 应被拒")
	}
	p3 := write(base)
	prof3, err := LoadProfile(p3)
	if err != nil {
		t.Fatal(err)
	}
	if prof3.ReadRatio != 0 {
		t.Fatal("缺省应为 0（关闭）")
	}
}
