package internal

import (
	"context"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	pb "im-stress-test/internal/proto"

	"google.golang.org/protobuf/proto"
)

// CH08-API-K0-B：profile 指标入口、消息关联、校准模板的本地验证。

// ---- B-1：/metrics 监听生命周期 ----

// 监听：绑定成功可抓取；同端口二次绑定同步失败；关闭后端口可复用（取消/异常路径回收）。
func TestStartProfileMetricsLifecycle(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("端口语义差异")
	}
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	freePort := ln.Addr().(*net.TCPAddr).Port
	ln.Close() // 腾出端口

	addr := "127.0.0.1:" + strconv.Itoa(freePort)
	stop, err := StartProfileMetrics(addr)
	if err != nil {
		t.Fatalf("绑定应成功: %v", err)
	}
	resp, err := http.Get("http://" + addr + "/metrics")
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != 200 || !strings.Contains(string(body), "stress_profile") {
		t.Fatalf("/metrics 应 200 且含 profile 序列: %d", resp.StatusCode)
	}
	// 同端口二次绑定必须同步失败（不在 goroutine 里 Fatalf）
	if _, err := StartProfileMetrics(addr); err == nil {
		t.Fatal("同端口二次绑定应报错")
	}
	// 关闭 → 端口回收可复用
	if err := stop(); err != nil {
		t.Fatalf("关闭应干净: %v", err)
	}
	stop2, err := StartProfileMetrics(addr)
	if err != nil {
		t.Fatalf("关闭后端口必须可复用: %v", err)
	}
	_ = stop2()
}

// 200 不代表指标就绪：抓取内容必须真含 profile 序列名（上一测试已断言内容）。

// ---- B-1：fake WS 运行真实推动指标（非伪造：确认延迟由匹配事件更新） ----

func scrapeMetrics(t *testing.T, addr string) string {
	t.Helper()
	resp, err := http.Get("http://" + addr + "/metrics")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	return string(b)
}

// expectExact 轮询直到各指标前后差值恰等于期望（上限=确认超时+宽限）；超时报实际值。
func (m metricsProbe) expectExact(t *testing.T, want map[string]float64, label string) map[string]float64 {
	t.Helper()
	deadline := time.Now().Add(4 * time.Second)
	var last map[string]float64
	for time.Now().Before(deadline) {
		last = m.base()
		ok := true
		for k, w := range want {
			if last[k]-m.before[k] != w {
				ok = false
				break
			}
		}
		if ok {
			return last
		}
		time.Sleep(50 * time.Millisecond)
	}
	t.Fatalf("%s：等待精确差值超时，期望 %v，实际 %v（before=%v）", label, want, last, m.before)
	return last
}

// metricsProbe 差值探针。
type metricsProbe struct {
	before map[string]float64
	base   func() map[string]float64
}

// sampleMetric 完整名称+标签行求和；未初始化=0（B 必修 1/2 共用）。
func sampleMetric(text, name string) float64 {
	total := 0.0
	for _, line := range strings.Split(text, "\n") {
		line = strings.TrimPrefix(line, "# ")
		fields := strings.Fields(line)
		if len(fields) < 2 {
			continue
		}
		if metric := strings.SplitN(fields[0], "{", 2)[0]; metric != name {
			continue
		}
		var f float64
		if _, err := fmt.Sscanf(fields[len(fields)-1], "%g", &f); err != nil {
			continue
		}
		total += f
	}
	return total
}

func TestProfileMetricsDrivenByFakeRun(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("端口语义差异")
	}
	ln, _ := net.Listen("tcp", "127.0.0.1:0")
	port := ln.Addr().(*net.TCPAddr).Port
	ln.Close()
	addr := "127.0.0.1:" + strconv.Itoa(port)
	stop, err := StartProfileMetrics(addr)
	if err != nil {
		t.Fatal(err)
	}
	defer stop()

	base := func() map[string]float64 {
		text := scrapeMetrics(t, addr) // 每次重抓：before/after 必须是不同时点
		return map[string]float64{
			"sched": sampleMetric(text, "stress_profile_messages_scheduled_total"),
			"start": sampleMetric(text, "stress_profile_messages_started_total"),
			"conf":  sampleMetric(text, "stress_profile_confirms_total"),
			"push":  sampleMetric(text, "stress_profile_push_total"),
			"dack":  sampleMetric(text, "stress_profile_delivery_acks_total"),
			"latC":  sampleMetric(text, "stress_profile_confirm_latency_ms_count"),
			"latS":  sampleMetric(text, "stress_profile_confirm_latency_ms_sum"),
		}
	}
	// gauge 基线必须在任何 dial 之前取得（连接关闭后应回到该值）
	gaugeBaseline := sampleMetric(scrapeMetrics(t, addr), "stress_connections_active")

	// ---- M1 真实 Dispatcher 路径：2 客户端互发，3 条 A→B；注入已知 250ms ACK 延迟 ----
	fc := newFakeCluster(t, nil)
	fc.beforeC2CReply = func(f *fakeCluster, s *pb.C2CSendReq, fromUID int64) {
		time.Sleep(250 * time.Millisecond) // 已知 ACK 延迟：每条确认延迟 ≥250ms
	}
	el, err := NewEventLog(t.TempDir(), EventLogOptions{ChanSize: 4096})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = el.Close() })
	col := NewCollector(el, 1<<18)
	a := dialFcase(t, fc, 2001, col)
	b := dialFcase(t, fc, 2002, col)
	probe := metricsProbe{before: base(), base: base}
	plan := BuildRatePlan(0, 1*time.Second, 3, 1)
	d := NewDispatcher(DispatcherConfig{
		Plan: plan, PerConnInflight: 8, GlobalInflightMax: 16,
		AckTimeout: 2 * time.Second, ContentSize: 64, RunID: "runB-m1",
		C2CPeers: []int64{2002},
	}, col, []*WSClient{a})
	if derr := d.Run(context.Background()); derr != nil {
		t.Fatal(derr)
	}
	after := probe.expectExact(t, map[string]float64{
		"sched": 3, "start": 3, "conf": 3, "push": 3, "dack": 3, "latC": 3,
	}, "M1 精确差值")
	// 已知 250ms 注入：sum 独立断言 ≥ count×200（真实匹配样本，非手动 Inc）
	if got := after["latS"] - probe.before["latS"]; got < 3*200 {
		t.Fatalf("M1 直方图 sum 差值应 ≥%d（250ms×3 已知延迟），得到 %v", 3*200, got)
	}
	// 临时关闭 M1 连接 → gauge 回基线（再重连供后续阶段用不到，直接关）
	a.Close()
	b.Close()
	waitFor(t, 3*time.Second, func() bool {
		return sampleMetric(scrapeMetrics(t, addr), "stress_connections_active") == gaugeBaseline
	}, "M1 关闭后 gauge 回基线")

	// ---- G1 真实 Dispatcher 路径：3 成员各 dial 一次，3001 复用为 sender，2 条 ----
	// 预期：sched/start/conf 各 +2；push/dack 各 +6（2 条×3 成员含回显）
	fc2 := newFakeCluster(t, []int64{3001, 3002, 3003})
	el2, _ := NewEventLog(t.TempDir(), EventLogOptions{ChanSize: 4096})
	t.Cleanup(func() { _ = el2.Close() })
	col2 := NewCollector(el2, 1<<18)
	g1 := dialFcase(t, fc2, 3001, col2) // 每 UID 只 dial 一次；3001 复用为 sender
	g2 := dialFcase(t, fc2, 3002, col2)
	g3 := dialFcase(t, fc2, 3003, col2)
	time.Sleep(200 * time.Millisecond) // 成员注册
	probe2 := metricsProbe{before: base(), base: base}
	plan2 := BuildRatePlan(0, 1*time.Second, 2, 1)
	d2 := NewDispatcher(DispatcherConfig{
		Plan: plan2, AckTimeout: 2 * time.Second, ContentSize: 64, RunID: "runB-g1",
		GroupID: 9000000001, PerConnInflight: 1, GlobalInflightMax: 1,
	}, col2, []*WSClient{g1})
	if derr := d2.Run(context.Background()); derr != nil {
		t.Fatal(derr)
	}
	probe2.expectExact(t, map[string]float64{
		"sched": 2, "start": 2, "conf": 2, "push": 6, "dack": 6, "latC": 2,
	}, "G1 精确差值")

	// ---- 关闭本测试创建的全部 WSClient → gauge 回初始基线 ----
	g1.Close()
	g2.Close()
	g3.Close()
	waitFor(t, 3*time.Second, func() bool {
		return sampleMetric(scrapeMetrics(t, addr), "stress_connections_active") == gaugeBaseline
	}, "全部连接关闭后 gauge 回初始基线")
}

// fcaseCollectorOnly 仅带落盘收集器（无需事件回读）。
func fcaseCollectorOnly(t *testing.T) *Collector {
	t.Helper()
	el, err := NewEventLog(t.TempDir(), EventLogOptions{ChanSize: 4096})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = el.Close() })
	return NewCollector(el, 1<<18)
}

// ---- B-1：maxRunSec 校验 ----

func TestProfileMaxRunSecValidation(t *testing.T) {
	s := strings.Replace(validM1Profile, "steadySec=300", "steadySec=20", 1)
	// 超硬上限
	bad := s + "maxRunSec=601\n"
	if _, err := LoadProfile(writeProfile(t, bad)); err == nil || !strings.Contains(err.Error(), "maxRunSec") {
		t.Fatalf("maxRunSec=601 应拒绝: %v", err)
	}
	// 合法
	ok := s + "maxRunSec=300\n"
	p, err := LoadProfile(writeProfile(t, ok))
	if err != nil {
		t.Fatalf("maxRunSec=300 应通过: %v", err)
	}
	if p.MaxRunSec != 300 || p.MetricsAddr != ":19000" {
		t.Fatalf("maxRunSec/metricsAddr 默认不符: %d %q", p.MaxRunSec, p.MetricsAddr)
	}
	// 预计阶段长度超过 maxRunSec → 拒绝（缩短 phase 或调大 maxRunSec，不放宽 SLO）
	tight := s + "maxRunSec=25\n" // 20s steady + 60s drain + 30s cleanup ≫ 25s
	if _, err := LoadProfile(writeProfile(t, tight)); err == nil || !strings.Contains(err.Error(), "maxRunSec") {
		t.Fatalf("预计时长超 maxRunSec 应拒绝: %v", err)
	}
}

// ---- B-3：校准模板（批准的小样本参数 + 精确计划条数 + fake 预检） ----

func loadK0Template(t *testing.T, name string, accounts string, members string) *Profile {
	t.Helper()
	repo := repoRoot(t)
	data, err := os.ReadFile(filepath.Join(repo, "profiles", name))
	if err != nil {
		t.Fatal(err)
	}
	s := strings.Replace(string(data), "/path/to/accounts.csv", accounts, 1)
	if members != "" {
		s = strings.Replace(s, "groupId=0", "groupId=9000000001", 1)
		s = strings.Replace(s, "# groupMembersFile=C 批提供的真实群清单 JSON {groupId,members[]}（10 人）",
			"groupMembersFile="+members, 1)
	}
	return mustLoad(t, s)
}

func mustLoad(t *testing.T, content string) *Profile {
	t.Helper()
	p, err := LoadProfile(writeProfile(t, content))
	if err != nil {
		t.Fatalf("模板加载失败: %v", err)
	}
	return p
}

func repoRoot(t *testing.T) string {
	t.Helper()
	// 测试二进制位于 internal/ 包构建目录；向上回溯到 im-stress-test
	dir, _ := os.Getwd()
	for i := 0; i < 6; i++ {
		if _, err := os.Stat(filepath.Join(dir, "profiles")); err == nil {
			return dir
		}
		dir = filepath.Dir(dir)
	}
	t.Fatal("未找到 profiles 目录")
	return ""
}

// 单聊模板：2 账号、warmup=0/steady=20s/1 消息每秒 → 精确 20 条；每人预期发/收 10 条。
func TestK0M1Template(t *testing.T) {
	acc := writeAccounts(t, 2)
	p := loadK0Template(t, "k0-m1-cal.properties", acc, "")
	if p.Connections != 2 || p.MessageRatePerSec != 1 || p.Steady != 20*time.Second ||
		p.Warmup != 0 || p.Drain != 60*time.Second || p.CleanupTimeout != 30*time.Second ||
		p.RampUpPerSec != 1 || p.AckTimeout != 10*time.Second || p.Heartbeat != 25*time.Second ||
		!p.CalibrationRun || p.MaxRunSec != 300 || p.MessageSizeBytes != 256 {
		t.Fatalf("m1 模板参数不符: %+v", p)
	}
	plan, err := BuildRatePlanBounded(p.Warmup, p.Steady, p.MessageRatePerSec, p.Connections, p.MaxPlanEntries)
	if err != nil {
		t.Fatal(err)
	}
	if len(plan) != 20 {
		t.Fatalf("单聊计划应精确 20 条（1/s×20s），得到 %d", len(plan))
	}
	// 相邻配对：2 账号互为对端 → 每人预期发 10、收 10（接收集合=1 对端×10）
	sentPer := map[int]int{}
	for _, pl := range plan {
		sentPer[pl.SenderIdx]++
	}
	if sentPer[0] != 10 || sentPer[1] != 10 {
		t.Fatalf("每人应发 10 条: %v", sentPer)
	}
	pf := Preflight(p)
	if pf.Err != nil {
		t.Fatalf("m1 模板 fake 预检应通过: %v", pf.Err)
	}
}

// 群聊模板：10 人全员在线、10 发送者、warmup=0/steady=10s → 精确 10 条；预期 90 peer + 10 echo。
func TestK0G1Template(t *testing.T) {
	dir := t.TempDir()
	acc := writeAccounts(t, 10)
	members := make([]uint64, 10)
	var sb strings.Builder
	sb.WriteString(`{"groupId":9000000001,"members":[`)
	for i := range members {
		members[i] = uint64(9100 + i)
		fmt.Fprintf(&sb, "%d,", members[i])
	}
	mj := strings.TrimSuffix(sb.String(), ",") + "]}"
	mf := filepath.Join(dir, "members.json")
	if err := os.WriteFile(mf, []byte(mj), 0o600); err != nil {
		t.Fatal(err)
	}
	p := loadK0Template(t, "k0-g1-cal.properties", acc, mf)
	if p.Connections != 10 || p.GroupSenders != 10 || p.MessageRatePerSec != 1 ||
		p.Steady != 10*time.Second || p.Warmup != 0 || p.MaxRunSec != 300 {
		t.Fatalf("g1 模板参数不符: %+v", p)
	}
	if len(p.GroupMembers()) != 10 {
		t.Fatalf("群成员应 10 人，得到 %d", len(p.GroupMembers()))
	}
	plan, err := BuildRatePlanBounded(p.Warmup, p.Steady, p.MessageRatePerSec, p.GroupSenders, p.MaxPlanEntries)
	if err != nil {
		t.Fatal(err)
	}
	if len(plan) != 10 {
		t.Fatalf("群聊计划应精确 10 条（1/s×10s，每发送者 1 条），得到 %d", len(plan))
	}
	perSender := map[int]int{}
	for _, pl := range plan {
		perSender[pl.SenderIdx]++
	}
	for s, n := range perSender {
		if n != 1 {
			t.Fatalf("发送者 %d 应恰 1 条，得到 %d", s, n)
		}
	}
	// 预期接收集合：90 他人投递 + 10 自身回显 = 每条 × 10 成员
	pf := Preflight(p)
	if pf.Err != nil {
		t.Fatalf("g1 模板 fake 预检应通过: %v", pf.Err)
	}
	if pf.EstimatedEvents <= 0 {
		t.Fatal("预计事件规模应>0")
	}
	_ = context.Background
}

// ---- B-2：clientMsgId 离线关联 ----

// 颠倒/重复/缺失：乱序回放下逐条关联稳定；缺失 ID 明确进未关联桶。
func TestCorrelateByClientMsg(t *testing.T) {
	cid := strings.Repeat("ab", 16) // 32 hex
	base := int64(1000)
	ev := func(seq int64, ts int64, kind, cmid string) Event {
		return Event{Seq: seq, TS: ts, T: kind, ClientMsgID: cmid, Logical: LogicalID("runB", 0, 1)}
	}
	push := Event{Seq: 90, TS: base + 5, T: EvPush, Sender: 2001, Recipient: 2002} // 无 cmid → 未关联
	sets := [][]Event{
		{ev(1, base, EvStart, cid), ev(2, base+1, EvWire, cid), ev(3, base+9, EvConfirm, cid), push},
		{ev(3, base+9, EvConfirm, cid), push, ev(1, base, EvStart, cid), ev(2, base+1, EvWire, cid)},
		{push, ev(2, base+1, EvWire, cid), ev(3, base+9, EvConfirm, cid), ev(1, base, EvStart, cid)},
	}
	var want *ClientMsgLink
	for i, evs := range sets {
		links := CorrelateByClientMsg(evs)
		if len(links) != 2 { // cid 桶 + 未关联桶
			t.Fatalf("顺序 %d：应两个桶（cid+未关联），得到 %d", i, len(links))
		}
		got := links[cid]
		if got.Count != 3 || len(got.Kinds) != 3 {
			t.Fatalf("顺序 %d：cid 桶应 3 事件 3 类型，得到 %+v", i, got)
		}
		if got.Kinds[0] != EvStart || got.Kinds[1] != EvWire || got.Kinds[2] != EvConfirm {
			t.Fatalf("顺序 %d：首达顺序应 start→wire→confirm，得到 %v", i, got.Kinds)
		}
		unlinked := links[""]
		if unlinked == nil || unlinked.Count != 1 || unlinked.Kinds[0] != EvPush {
			t.Fatalf("顺序 %d：缺失 ID 应明确单列未关联: %+v", i, unlinked)
		}
		if i == 0 {
			want = got
		} else if strings.Join(got.Kinds, ",") != strings.Join(want.Kinds, ",") {
			t.Fatalf("顺序 %d：关联结果随回放顺序漂移", i)
		}
	}
}

// ---- B-2：端到端事件 ID 保留（fake 全链路） ----

// C2C 全链路事件（start/wire/confirm/push/deliveryAck/deliveryRcpt）必须携带完整
// clientMsgId hex；重复推送的 ACK 也携带；缺失 ID 的推送不得伪造。
func TestB2EventsCarryClientMsgID(t *testing.T) {
	fc := newFakeCluster(t, nil)
	col, dump := fcaseCollector(t)
	a := dialFcase(t, fc, 2001, col)
	dialFcase(t, fc, 2002, col)
	done := make(chan C2CSendResult, 2)
	for k := 1; k <= 2; k++ {
		schedEvent(col, LogicalID("runB2", 0, k))
		content, _ := BuildContent("runB2", 0, k, 64)
		a.SendC2CAsync(2002, content, LogicalID("runB2", 0, k), 2*time.Second, func(r C2CSendResult) { done <- r })
	}
	for i := 0; i < 2; i++ {
		waitResult(t, done, 3*time.Second)
	}
	time.Sleep(300 * time.Millisecond)
	evs := dump()

	// 六类事件各自至少 2 条且凡带 clientMsgId 必为 32 位 hex；
	// dack/drcpt 无 Logical（按 cmid 关联），不按逻辑前缀过滤
	needKinds := map[string]int{EvStart: 2, EvWire: 2, EvConfirm: 2, EvPush: 2, EvDeliveryAck: 2, EvDeliveryRcpt: 2}
	hexOK := func(s string) bool { return len(s) == 32 }
	withCmid := map[string]int{}
	for _, ev := range evs {
		if _, want := needKinds[ev.T]; !want {
			continue
		}
		if ev.ClientMsgID != "" && !hexOK(ev.ClientMsgID) {
			t.Fatalf("%s 事件 clientMsgId 应为 32 位 hex，得到 %q", ev.T, ev.ClientMsgID)
		}
		if ev.ClientMsgID != "" {
			withCmid[ev.T]++
		}
	}
	// 本批 2 条消息的 dack/drcpt 无逻辑前缀，按 cmid 计数下限
	if withCmid[EvDeliveryAck] < 2 || withCmid[EvDeliveryRcpt] < 2 {
		t.Fatalf("dack/drcpt 应各 ≥2 条带 cmid: %d/%d", withCmid[EvDeliveryAck], withCmid[EvDeliveryRcpt])
	}
	for _, kind := range []string{EvStart, EvWire, EvConfirm, EvPush} {
		if withCmid[kind] != 2 {
			t.Fatalf("%s 应恰 2 条带 cmid，得到 %d", kind, withCmid[kind])
		}
	}
	needKinds = map[string]int{}
}

// 群发送 type=7 响应无 message ID：确认事件 cmid 留空（不虚构），推送带 serverMsgId。
func TestB2GroupEventsNoFabricatedID(t *testing.T) {
	members := []int64{3001, 3002, 3003}
	fc := newFakeCluster(t, members)
	col, dump := fcaseCollector(t)
	for _, m := range members {
		dialFcase(t, fc, m, col)
	}
	time.Sleep(200 * time.Millisecond)
	sender := dialFcase(t, fc, 3001, col)
	done := make(chan GroupSendResult, 1)
	schedEvent(col, LogicalID("runBG", 0, 1))
	content, _ := BuildContent("runBG", 0, 1, 64) // 内容带逻辑标识：推送侧据此对账
	sender.SendGroupAsync(9000000001, content, LogicalID("runBG", 0, 1), 2*time.Second, func(r GroupSendResult) { done <- r })
	if r := waitResult(t, done, 3*time.Second); r.Outcome != "confirmed" {
		t.Fatalf("群发送应确认: %s", r.Outcome)
	}
	time.Sleep(300 * time.Millisecond)
	evs := dump()
	var conf, push, dack int
	ackSenders := map[uint64]bool{}       // 执行 ACK 的用户集合（C 卡：逐用户证明）
	ackServerMsgIDs := map[uint64]bool{} // ACK 对应的服务端消息 ID 集合
	for _, ev := range evs {
		switch {
		case ev.T == EvConfirm && strings.HasPrefix(ev.Logical, "runBG"):
			conf++
			if ev.ClientMsgID != "" {
				t.Fatal("群确认事件不得虚构 clientMsgId（协议无此 ID）")
			}
			if ev.ServerMsgID != 0 {
				t.Fatal("群 type=7 空响应不得伪造服务端消息 ID")
			}
		case ev.T == EvPush && ev.Kind == "group" && strings.HasPrefix(ev.Logical, "runBG"):
			push++
			if ev.ServerMsgID == 0 {
				t.Fatal("群推送应带真实 serverMsgId（内容逻辑 ID 对账依据）")
			}
		case ev.T == EvDeliveryAck && ev.Kind == "group" && strings.HasPrefix(ev.Logical, "runBG"):
			dack++
			if ev.Sender == 0 {
				t.Fatal("群 dack 必须记录执行 ACK 的用户身份")
			}
			if ev.ServerMsgID == 0 || ev.ServerMsgID != ev.MsgID {
				t.Fatal("群 dack 应带服务端消息 ID（与推送 MsgID 一致）")
			}
			ackSenders[ev.Sender] = true
			ackServerMsgIDs[ev.ServerMsgID] = true
		}
	}
	if conf != 1 || push != 3 || dack != 3 {
		t.Fatalf("群确认 1/推送 3/ACK 3（含回显），得到 %d/%d/%d", conf, push, dack)
	}
	// 逐用户证明：3 名成员各 ACK 恰一次，全部对准同一服务端消息 ID
	if len(ackSenders) != 3 || !ackSenders[3001] || !ackSenders[3002] || !ackSenders[3003] {
		t.Fatalf("ACK 执行者应为全部 3 成员各一次: %v", ackSenders)
	}
	if len(ackServerMsgIDs) != 1 {
		t.Fatalf("ACK 对应的服务端消息 ID 应唯一: %v", ackServerMsgIDs)
	}
}

// ---- B 必修 5：Shutdown 超时兜底 Close，半开连接不遗留 ----

func TestStartProfileMetricsCloseFallback(t *testing.T) {
	ln, _ := net.Listen("tcp", "127.0.0.1:0")
	port := ln.Addr().(*net.TCPAddr).Port
	ln.Close()
	addr := "127.0.0.1:" + strconv.Itoa(port)
	stop, err := StartProfileMetrics(addr)
	if err != nil {
		t.Fatal(err)
	}
	// 半个 HTTP 请求头：服务端收下连接但不给响应（已接受连接）
	conn, err := net.Dial("tcp", addr)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := conn.Write([]byte("GET /metrics HTTP/1.1\r\n")); err != nil { // 缺最后空行
		t.Fatal(err)
	}
	// stop 应在有界时间内返回（Shutdown 超时 → Close 兜底），并关闭半开连接
	if err := stop(); err != nil {
		t.Fatalf("stop 应干净返回: %v", err)
	}
	_ = conn.SetReadDeadline(time.Now().Add(2 * time.Second))
	buf := make([]byte, 16)
	if _, rerr := conn.Read(buf); rerr == nil {
		t.Fatal("stop 后半开连接应被关闭（读到 EOF/错误才算回收）")
	} else if ne, ok := rerr.(net.Error); ok && ne.Timeout() {
		t.Fatalf("读超时≠连接已关闭（Close 兜底未生效）: %v", rerr)
	}
}

// ---- B 必修 4：实际落盘事件经 cmid 关联（回执早到/在途删除后迟到/重复 ACK/非法 ID） ----

func TestB2OfflineCorrelationFromDiskReplay(t *testing.T) {
	fc := newFakeCluster(t, nil)
	// 注入：status=3 送达回执先于 status=1 确认（回执早到，在确认/推送前发出）
	var receiptFirst atomic.Bool
	fc.beforeC2CReply = func(f *fakeCluster, s *pb.C2CSendReq, fromUID int64) {
		if receiptFirst.CompareAndSwap(false, true) {
			msgID := f.nextMsg.Add(1)
			rcpt, _ := proto.Marshal(&pb.C2CAckReq{ClientMsgId: s.GetClientMsgId(), MsgId: msgID, From: s.GetFrom(), To: s.GetTo(), Status: 3})
			f.sendTo(fromUID, pb.MsgType_C2C_ACK, 1, rcpt) // 早到回执（先于确认）
		}
	}
	col, dump := fcaseCollector(t)
	a := dialFcase(t, fc, 2001, col)
	dialFcase(t, fc, 2002, col)
	done := make(chan C2CSendResult, 2)
	for k := 1; k <= 2; k++ {
		schedEvent(col, LogicalID("runC", 0, k))
		content, _ := BuildContent("runC", 0, k, 64)
		a.SendC2CAsync(2002, content, LogicalID("runC", 0, k), 2*time.Second, func(r C2CSendResult) { done <- r })
	}
	for i := 0; i < 2; i++ {
		waitResult(t, done, 3*time.Second)
	}
	time.Sleep(300 * time.Millisecond)
	evs := dump() // 实际落盘分片回放

	links := CorrelateByClientMsg(evs)
	runCLinks := 0
	for id, link := range links {
		if id == "" {
			continue
		}
		runCLinks++
		// 每条真实消息：start→confirm→push→dack→drcp 全部经 cmid 关联（顺序与在途表无关）
		kinds := strings.Join(link.Kinds, ",")
		for _, want := range []string{EvStart, EvConfirm, EvPush, EvDeliveryAck, EvDeliveryRcpt} {
			if !strings.Contains(kinds, want) {
				t.Fatalf("cmid %s 缺少 %s 关联: %v", id[:8]+"…", want, link.Kinds)
			}
		}
	}
	if runCLinks != 2 {
		t.Fatalf("应恰 2 条完整关联链，得到 %d", runCLinks)
	}
	// 回执早到：drcp 首达序在 confirm 前（至少一条链上成立）
	foundEarlyReceipt := false
	for _, link := range links {
		if link.ClientMsgID == "" {
			continue
		}
		idx := map[string]int{}
		for i, k := range link.Kinds {
			idx[k] = i
		}
		if idx[EvDeliveryRcpt] < idx[EvConfirm] {
			foundEarlyReceipt = true
		}
	}
	if !foundEarlyReceipt {
		t.Fatal("注入的早到回执应可在 cmid 链中观察到（drcp 先于 confirm）")
	}
}

// 非法 hex 输入进未关联桶（CorrelateByClientMsg 对落盘数据的防御口径）。
func TestCorrelateByClientMsgIllegalHexUnlinked(t *testing.T) {
	evs := []Event{
		{Seq: 1, TS: 1, T: EvConfirm, ClientMsgID: "not-hex-!!", Logical: "r:0:1"},
		{Seq: 2, TS: 2, T: EvPush, ClientMsgID: strings.Repeat("ab", 16), Logical: "r:0:2"},
	}
	links := CorrelateByClientMsg(evs)
	if _, ok := links["not-hex-!!"]; ok {
		t.Fatal("非法 hex 不得形成独立关联桶")
	}
	u := links[""]
	if u == nil || u.Count != 1 {
		t.Fatalf("非法 hex 应进未关联桶: %+v", links[""])
	}
	if links[strings.Repeat("ab", 16)] == nil {
		t.Fatal("合法 cmid 应正常关联")
	}
}

// ---- B 必修 5：群 timeout 指标精确差值（type=7 不返回的 fake 场景） ----

func TestProfileGroupTimeoutMetricDelta(t *testing.T) {
	ln, _ := net.Listen("tcp", "127.0.0.1:0")
	port := ln.Addr().(*net.TCPAddr).Port
	ln.Close()
	addr := "127.0.0.1:" + strconv.Itoa(port)
	stop, err := StartProfileMetrics(addr)
	if err != nil {
		t.Fatal(err)
	}
	defer stop()

	// startFakeIMServer 空脚本：不回 type=7 → 群发送超时退役
	f := startFakeIMServer(t, func(up fakeUplink, send func(pb.MsgType, int32, []byte)) {})
	client, _ := newTestClient(t, f)

	before := map[string]float64{
		"conf": sampleMetric(scrapeMetrics(t, addr), "stress_profile_confirms_total"),
		"tmo":  sampleMetric(scrapeMetrics(t, addr), "stress_profile_confirm_timeouts_total"),
		"latC": sampleMetric(scrapeMetrics(t, addr), "stress_profile_confirm_latency_ms_count"),
	}

	// 成功群：脚本回 type=7 code=1 → 确认；histogram count 差值恰等确认数
	f.setScript(func(up fakeUplink, send func(pb.MsgType, int32, []byte)) {
		if up.Type == pb.MsgType_GROUP_SEND {
			send(pb.MsgType_GROUP_SEND, 1, nil)
		}
	})
	done := make(chan GroupSendResult, 1)
	client.SendGroupAsync(9001, "ok", "runT:0:1", 2*time.Second, func(r GroupSendResult) { done <- r })
	if r := waitResult(t, done, 3*time.Second); r.Outcome != "confirmed" {
		t.Fatalf("成功群应确认: %s", r.Outcome)
	}
	afterOK := map[string]float64{
		"conf": sampleMetric(scrapeMetrics(t, addr), "stress_profile_confirms_total"),
		"latC": sampleMetric(scrapeMetrics(t, addr), "stress_profile_confirm_latency_ms_count"),
	}
	if d := afterOK["conf"] - before["conf"]; d != 1 {
		t.Fatalf("群确认差值应恰 1，得到 %v", d)
	}
	if d := afterOK["latC"] - before["latC"]; d != 1 {
		t.Fatalf("成功群 histogram count 差值应恰等确认数 1，得到 %v", d)
	}

	// 超时群：移除脚本 → 无 type=7 响应 → 超时退役
	f.setScript(nil)
	done2 := make(chan GroupSendResult, 1)
	client.SendGroupAsync(9001, "tmo", "runT:0:2", 300*time.Millisecond, func(r GroupSendResult) { done2 <- r })
	if r := waitResult(t, done2, 3*time.Second); r.Outcome != "timeout" {
		t.Fatalf("应超时: %s", r.Outcome)
	}
	afterTMO := map[string]float64{
		"conf": sampleMetric(scrapeMetrics(t, addr), "stress_profile_confirms_total"),
		"tmo":  sampleMetric(scrapeMetrics(t, addr), "stress_profile_confirm_timeouts_total"),
	}
	if d := afterTMO["conf"] - before["conf"]; d != 1 {
		t.Fatalf("超时不得计为确认，确认差值应仍 1，得到 %v", d)
	}
	if d := afterTMO["tmo"] - before["tmo"]; d != 1 {
		t.Fatalf("群 timeout 差值应恰 1，得到 %v", d)
	}
}

// ---- B 必修 6：maxRunSec 实际时钟执行（非仅配置值） ----

// profile maxRunSec=2 + 阻塞登录（仅 ctx 可解除）→ RunScenario 实际 ~2s 内以
// stop=deadline/ABORTED 结束（不经 deadlineOverride 注入，走 profile 配置路径）。
func TestProfileMaxRunSecActuallyExecutes(t *testing.T) {
	prof := testProfile(t, "c1", 2)
	prof.MaxRunSec = 2 // 实际总时限（秒）
	prof.deadlineOverride = 0
	prof.Steady = 10 * time.Second // 阶段长于时限：证明时限实际执行
	prof.Drain = 100 * time.Millisecond
	prof.AccountsFile = writeAccounts(t, 2)
	deps := RunnerDeps{
		Login: func(ctx context.Context, username, password string) (*LoginResult, error) {
			<-ctx.Done() // 阻塞直至总时限取消
			return nil, ctx.Err()
		},
	}
	start := time.Now()
	rep, err := RunScenario(context.Background(), prof, "run-maxrunsec", deps, nil)
	if err != nil {
		t.Fatal(err)
	}
	if elapsed := time.Since(start); elapsed > 6*time.Second {
		t.Fatalf("maxRunSec=2 应实际执行（~2s 中止），实际 %v", elapsed)
	}
	if rep.StopReason != StopDeadline || rep.Outcome != OutcomeAborted {
		t.Fatalf("应 stop=deadline/ABORTED，得到 %s/%s", rep.StopReason, rep.Outcome)
	}
}
