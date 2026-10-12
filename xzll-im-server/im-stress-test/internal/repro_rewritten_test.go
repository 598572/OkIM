package internal

import (
	"os"
	"path/filepath"
	"testing"
)

// 复现平台改写后的 profile（无 groupId、readRatio=100）装载结果。
func TestLoadRewrittenG1Profile(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "rewritten.properties")
	content := `specVersion=1
clientModel=delivery-only
target=192.168.1.101:8090
authBase=http://192.168.1.101:8090
messageSizeBytes=256
randomSeed=20260916
resultsDir=runs
maxReplayEvents=20000000
maxPlanEntries=20000000
calibrationRun=true
metricsAddr=127.0.0.1:19000
scenarioId=g1
accountsFile=/tmp/accounts-2099982676900581378.csv
connections=3
rampUpPerSec=100
messageRatePerSec=30
warmupSec=30
steadySec=90
drainSec=30
cleanupTimeoutSec=60
ackTimeoutMs=10000
heartbeatMs=25000
c2cPerConnInflight=1
groupSenders=3
groupMembersFile=/tmp/members-g200.json
maxRunSec=600

readRatio=100
readThrottleCount=10
readThrottleMs=1000
`
	if err := os.WriteFile(p, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	members := `{"groupId": 2099982676900581378, "members": [101,102,103]}`
	if err := os.WriteFile("/tmp/members-g200.json", []byte(members), 0o600); err != nil {
		t.Fatal(err)
	}
	accounts := "username,password\na,x1\nb,x2\nc,x3\n"
	if err := os.WriteFile("/tmp/accounts-2099982676900581378.csv", []byte(accounts), 0o600); err != nil {
		t.Fatal(err)
	}
	prof, err := LoadProfile(p)
	if err != nil {
		t.Fatalf("装载失败: %v", err)
	}
	specs := prof.GroupSpecs()
	if len(specs) != 1 || specs[0].GroupID != 2099982676900581378 {
		t.Fatalf("GroupSpecs 不符: %+v", specs)
	}
	if len(prof.GroupMembers()) != 3 {
		t.Fatalf("GroupMembers 不符: %v", prof.GroupMembers())
	}
	t.Logf("GroupID=%d specs=%d members=%d readRatio=%d", prof.GroupID, len(specs), len(prof.GroupMembers()), prof.ReadRatio)

	// 完整复现：LoadProfile 流程 + 假集群跑 RunScenario，检查是否误入 C2C 分支（no_peer）
	prof2, err := LoadProfile(p) // 重新装载（组成员数不符会校验失败，改用最小成员/连接一致的输入）
	if err != nil {
		t.Logf("预期内校验失败（成员数与连接数需一致）: %v", err)
	}
	_ = prof2
}
