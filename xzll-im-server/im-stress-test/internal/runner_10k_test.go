package internal

// C1-10000 定向测试：连接上限 10000、c1 900s 时限、有界并发爬坡（≤64 在途、≤50/s）、
// deadline 取消（-race 下验证 worker 不触碰 stopReason）。

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

func TestPolicyAllows100000Rejects100001(t *testing.T) {
	// ch08 十万连接阶段：上限放宽至 100000（作者批准，2026-09-09）
	if err := ValidatePolicy([]string{"192.168.1.101:8090"}, 100000, "http://192.168.1.101:8090"); err != nil {
		t.Fatalf("100000 连接应放行: %v", err)
	}
	if err := ValidatePolicy([]string{"192.168.1.131:10001"}, 100000, "http://192.168.1.101:8090"); err != nil {
		t.Fatalf("直连 131 十万连接应放行: %v", err)
	}
	err := ValidatePolicy([]string{"192.168.1.101:8090"}, 100001, "http://192.168.1.101:8090")
	if err == nil {
		t.Fatal("100001 连接应拒绝")
	}
}

func loadProps(t *testing.T, body string) (*Profile, error) {
	t.Helper()
	p := filepath.Join(t.TempDir(), "p.properties")
	if err := os.WriteFile(p, []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
	return LoadProfile(p)
}

func TestProfileC1MaxRunSec900Others600(t *testing.T) {
	mk := func(scenario string, runSec int) string {
		return fmt.Sprintf(`specVersion=1
scenarioId=%s
clientModel=delivery-only
target=192.168.1.101:8090
accountsFile=/tmp/acc.csv
connections=1
rampUpPerSec=50
messageRatePerSec=0
warmupSec=0
steadySec=300
drainSec=60
cleanupTimeoutSec=60
maxRunSec=%d
calibrationRun=true
`, scenario, runSec)
	}
	if _, err := loadProps(t, mk("c1", 900)); err != nil {
		t.Fatalf("c1 maxRunSec=900 应放行: %v", err)
	}
	if _, err := loadProps(t, mk("c1", 901)); err == nil {
		t.Fatal("c1 maxRunSec=901 应拒绝")
	}
	if _, err := loadProps(t, mk("m1", 900)); err == nil {
		t.Fatal("m1 maxRunSec=900 应拒绝（仍为 600）")
	}
	if _, err := loadProps(t, mk("g1", 900)); err == nil {
		t.Fatal("g1 maxRunSec=900 应拒绝（仍为 600）")
	}
}

func TestFormalC1Allows100And10000Only(t *testing.T) {
	mk := func(conns, ramp int) string {
		return fmt.Sprintf(`specVersion=1
scenarioId=c1
clientModel=delivery-only
target=192.168.1.101:8090
accountsFile=/tmp/acc.csv
connections=%d
rampUpPerSec=%d
messageRatePerSec=0
warmupSec=60
steadySec=300
drainSec=60
cleanupTimeoutSec=60
maxRunSec=900
calibrationRun=false
`, conns, ramp)
	}
	for _, tc := range []struct{ conns, ramp int }{{100, 3}, {10000, 50}} {
		if _, err := loadProps(t, mk(tc.conns, tc.ramp)); err != nil {
			t.Fatalf("正式 C1 %d 连接应放行: %v", tc.conns, err)
		}
	}
	if _, err := loadProps(t, mk(5000, 50)); err == nil {
		t.Fatal("正式 C1 5000 连接应拒绝（仅 100/10000）")
	}
}

// 有界并发：≤64 在途、启动节奏 ≤50/s（profile 100/s 被钳制）、全部建连成功。
func TestRampBoundedRateAndConcurrency(t *testing.T) {
	fc := newFakeCluster(t, nil)
	const total = 200
	prof := testProfile(t, "c1", total)
	prof.AccountsFile = writeAccounts(t, total)
	prof.RampUpPerSec = 100 // 会被钳制到 50/s
	prof.Warmup = 0
	prof.Steady = 200 * time.Millisecond
	prof.Drain = 10 * time.Millisecond

	var inflight, maxInflight atomic.Int64
	var timesMu sync.Mutex
	var startTimes []time.Time
	deps := RunnerDeps{
		Login: func(ctx context.Context, username, password string) (*LoginResult, error) {
			n := inflight.Add(1)
			for {
				old := maxInflight.Load()
				if n <= old || maxInflight.CompareAndSwap(old, n) {
					break
				}
			}
			timesMu.Lock()
			startTimes = append(startTimes, time.Now())
			timesMu.Unlock()
			time.Sleep(20 * time.Millisecond)
			inflight.Add(-1)
			nn, err := strconv.Atoi(username[1:])
			if err != nil {
				return nil, err
			}
			return &LoginResult{Token: "fake", UID: 3000 + int64(nn)}, nil
		},
		Dial: func(ctx context.Context, target string, uid int64, token string) (*WSClient, error) {
			return NewWSClientContext(ctx, fc.host, uid, token, nil)
		},
	}
	rep, err := RunScenario(context.Background(), prof, "run-10k-rate", deps, nil)
	if err != nil {
		t.Fatal(err)
	}
	if rep.Conn.LoginAttempts != total || rep.Conn.HandshakeOK != total {
		t.Fatalf("应 %d 全部建连: %+v", total, rep.Conn)
	}
	if got := maxInflight.Load(); got > 64 {
		t.Fatalf("在途并发 %d 超过 64", got)
	}
	timesMu.Lock()
	defer timesMu.Unlock()
	if len(startTimes) < 52 {
		t.Fatalf("登录次数不足: %d", len(startTimes))
	}
	span := startTimes[50].Sub(startTimes[0])
	if span < 900*time.Millisecond {
		t.Fatalf("前 51 次启动仅 %v，启动速率未被钳制到 50/s", span)
	}
	if max := startTimes[len(startTimes)-1].Sub(startTimes[0]); max < 3*time.Second {
		t.Fatalf("200 次启动总跨度 %v，应 ≥4s（50/s）", max)
	}
}

// deadline 取消：阻塞 Login 感知 ctx，-race 下 worker 不得触碰 stopReason。
func TestRampDeadlineCancelNoRace(t *testing.T) {
	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "c1", 20)
	prof.AccountsFile = writeAccounts(t, 20)
	prof.MaxRunSec = 1
	prof.RampUpPerSec = 5
	deps := RunnerDeps{
		Login: func(ctx context.Context, username, password string) (*LoginResult, error) {
			select {
			case <-ctx.Done():
				return nil, ctx.Err()
			case <-time.After(10 * time.Second):
				return &LoginResult{Token: "fake", UID: 1}, nil
			}
		},
		Dial: func(ctx context.Context, target string, uid int64, token string) (*WSClient, error) {
			return NewWSClientContext(ctx, fc.host, uid, token, nil)
		},
	}
	start := time.Now()
	rep, err := RunScenario(context.Background(), prof, "run-10k-deadline", deps, nil)
	if err != nil {
		t.Fatal(err)
	}
	if elapsed := time.Since(start); elapsed > 5*time.Second {
		t.Fatalf("deadline 后应尽快返回，实际 %v", elapsed)
	}
	if rep.StopReason != StopDeadline {
		t.Fatalf("应 deadline，得到 %s", rep.StopReason)
	}
}
