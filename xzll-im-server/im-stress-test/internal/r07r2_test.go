package internal

import (
	"context"
	"crypto/sha1"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"net"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	pb "im-stress-test/internal/proto"

	"github.com/gorilla/websocket"
	"google.golang.org/protobuf/proto"
)

// R07 第二轮返工回归：校准标识、跨边界 cohort、真实首达、停止准确轮次等。

// ---- R2-1：校准标识不可冒充正式场景 ----

// 反例：两用户 M1、warmup=0、steady=1s、drain=1s、calibrationRun=false ——
// 既不是正式模板（1000 连接/500 对 + 60/300/60/60）也不是校准运行，必须拒绝。
func TestProfileFormalTemplateEnforced(t *testing.T) {
	nonCalib := strings.Replace(validM1Profile, "calibrationRun=true", "calibrationRun=false", 1)
	// 小规模缩短 M1 未标校准 → 拒绝
	small := nonCalib
	small = strings.Replace(small, "connections=100", "connections=2", 1)
	small = strings.Replace(small, "warmupSec=60", "warmupSec=0", 1)
	small = strings.Replace(small, "steadySec=300", "steadySec=1", 1)
	small = strings.Replace(small, "drainSec=60", "drainSec=1", 1)
	if _, err := LoadProfile(writeProfile(t, small)); err == nil || !strings.Contains(err.Error(), "calibrationRun") {
		t.Fatalf("小规模缩短 M1 未标校准应拒绝并提示 calibrationRun，得到 %v", err)
	}
	// 同参数标校准 → 允许
	small = strings.Replace(small, "calibrationRun=false", "calibrationRun=true", 1)
	if _, err := LoadProfile(writeProfile(t, small)); err != nil {
		t.Fatalf("校准运行允许小规模缩短: %v", err)
	}
	// 正式阶段但连接数不是 1000 → 仍拒绝（正式 M1=1000 连接=500 对）
	small2 := nonCalib // connections=100, 60/300/60/60
	if _, err := LoadProfile(writeProfile(t, small2)); err == nil || !strings.Contains(err.Error(), "calibrationRun") {
		t.Fatalf("100 连接 M1 未标校准应拒绝（正式模板需 1000 连接），得到 %v", err)
	}
	// 正式 M1 模板（1000 连接=500 对）未标校准：万连接档放宽后 1000 连接是
	// 合法正式形态，应放行；连接数不是 1000 的"正式"声明仍按模板不符拒绝。
	formalM1 := nonCalib
	formalM1 = strings.Replace(formalM1, "connections=100", "connections=1000", 1)
	if _, err := LoadProfile(writeProfile(t, formalM1)); err != nil {
		t.Fatalf("正式 M1 模板（1000 连接）应放行: %v", err)
	}
	wrongM1 := nonCalib
	wrongM1 = strings.Replace(wrongM1, "connections=100", "connections=500", 1)
	if _, err := LoadProfile(writeProfile(t, wrongM1)); err == nil || !strings.Contains(err.Error(), "calibrationRun") {
		t.Fatalf("非 1000 连接的 M1 未标校准应按模板不符拒绝，得到 %v", err)
	}
	// 正式 C1 模板（100 连接、60/300/60/60、无消息）未标校准 → 允许（保护内的正式形态）
	formalC1 := strings.Replace(nonCalib, "scenarioId=m1", "scenarioId=c1", 1)
	formalC1 = strings.Replace(formalC1, "messageRatePerSec=100", "messageRatePerSec=0", 1)
	if p, err := LoadProfile(writeProfile(t, formalC1)); err != nil {
		t.Fatalf("正式 C1 模板（100 连接/60-300-60-60）应允许: %v", err)
	} else if p.CalibrationRun {
		t.Fatal("正式 C1 不应被标记为校准")
	}
	// 正式 C1 但缩短稳态未标校准 → 拒绝
	shortC1 := strings.Replace(formalC1, "steadySec=300", "steadySec=10", 1)
	if _, err := LoadProfile(writeProfile(t, shortC1)); err == nil || !strings.Contains(err.Error(), "calibrationRun") {
		t.Fatalf("缩短阶段的 C1 未标校准应拒绝，得到 %v", err)
	}
	// G1：成员 <200 的群未标校准 → 拒绝（正式 G1=200/500/1000 成员全员在线）
	dir := t.TempDir()
	mf := filepath.Join(dir, "members.json")
	os.WriteFile(mf, []byte(`{"groupId":9000000001,"members":[3001,3002,3003,3004]}`), 0o644)
	g1small := strings.Replace(nonCalib, "scenarioId=m1", "scenarioId=g1", 1)
	g1small = strings.Replace(g1small, "connections=100", "connections=4", 1)
	g1small += "groupMembersFile=" + mf + "\ngroupSenders=2\ngroupId=9000000001\n"
	if _, err := LoadProfile(writeProfile(t, g1small)); err == nil || !strings.Contains(err.Error(), "calibrationRun") {
		t.Fatalf("4 成员 G1 未标校准应拒绝，得到 %v", err)
	}
	g1small = strings.Replace(g1small, "calibrationRun=false", "calibrationRun=true", 1)
	if _, err := LoadProfile(writeProfile(t, g1small)); err != nil {
		t.Fatalf("标校准的小群 G1 应允许: %v", err)
	}
}

// 报告携带校准标识：calibrationRun=false 只在正式模板下可能，且必须进报告。
func TestReportCarriesCalibrationFlag(t *testing.T) {
	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "c1", 2) // CalibrationRun=true（校准小规模）
	prof.Steady = 200 * time.Millisecond
	prof.Drain = 100 * time.Millisecond
	prof.AccountsFile = writeAccounts(t, 2)
	rep, err := RunScenario(context.Background(), prof, "run-calib-flag", fakeLoginDeps(fc), nil)
	if err != nil {
		t.Fatal(err)
	}
	if !rep.Calibration {
		t.Fatal("校准运行的报告必须携带 calibrationRun=true")
	}
}

// ---- 分配前校验的无大分配证明（R2 要求强化：仅断言错误不够） ----

// LoadProfile 在非法预算参数上不得触发计划级分配：观测 TotalAlloc 增量。
// 旧实现（先 make 计划再返回错误）在此会分配 ~160MB（20000/s×330s≈660 万条×24B）。
func TestProfileValidationNoLargeAllocation(t *testing.T) {
	s := validM1Profile + "maxPlanEntries=0\n"
	s = strings.Replace(s, "messageRatePerSec=100", "messageRatePerSec=20000", 1)
	s = strings.Replace(s, "connections=100", "connections=4", 1)
	path := writeProfile(t, s)

	var before, after runtime.MemStats
	runtime.GC()
	runtime.ReadMemStats(&before)
	_, err := LoadProfile(path)
	runtime.ReadMemStats(&after)
	if err == nil {
		t.Fatal("maxPlanEntries=0 应报错")
	}
	if grew := after.TotalAlloc - before.TotalAlloc; grew > 8<<20 {
		t.Fatalf("校验路径不得做大分配（应 <8MB，实际 %.1fMB）——旧实现先分配计划再报错也会通过仅断言错误的测试",
			float64(grew)/(1<<20))
	}
	// 纯估算路径：零分配量级
	allocs := testing.AllocsPerRun(20, func() {
		_, _ = EstimatePlanEntries(60*time.Second, 300*time.Second, 100)
	})
	if allocs > 3 {
		t.Fatalf("EstimatePlanEntries 应为纯算术（≤3 次分配），实际 %f", allocs)
	}
}

// ---- R2-5：稳态接收统计按逻辑消息 cohort 归属（跨边界不稀释） ----

// 反例：2000 条预热期计划消息延迟到稳态窗口内各推送一次 + 稳态本批 1 条消息推送 3 次。
// 重复率必须按逻辑发送 cohort 归属 = 2/3（FAIL），不得被预热延迟送达稀释成 2/2003（PASS）。
func TestReconWarmupDelayedDeliveryNotDiluteDup(t *testing.T) {
	base := int64(10_000_000)
	steadyStart := base + 20_000
	steadyEnd := steadyStart + 10_000
	deadline := steadyEnd + 60_000
	var evs []Event
	for k := 1; k <= 2000; k++ { // 预热计划（sched 在稳态前），推送延迟到稳态窗口内
		lid := LogicalID("runT", 0, k)
		evs = append(evs,
			Event{T: EvSched, TS: base + int64(k), Logical: lid},
			Event{T: EvStart, TS: base + int64(k) + 1, Logical: lid, Sender: 2001, Recipient: 2002},
			Event{T: EvWire, TS: base + int64(k) + 2, Logical: lid},
			Event{T: EvConfirm, TS: base + int64(k) + 10, Logical: lid},
			Event{T: EvPush, TS: steadyStart + int64(k), Logical: lid, Sender: 2001, Recipient: 2002},
		)
	}
	lid := LogicalID("runT", 1, 10001) // 稳态本批 1 条：推送 3 次
	evs = append(evs,
		Event{T: EvSched, TS: steadyStart + 100, Logical: lid},
		Event{T: EvStart, TS: steadyStart + 101, Logical: lid, Sender: 2002, Recipient: 2001},
		Event{T: EvWire, TS: steadyStart + 102, Logical: lid},
		Event{T: EvConfirm, TS: steadyStart + 110, Logical: lid},
		Event{T: EvPush, TS: steadyStart + 200, Logical: lid, Sender: 2002, Recipient: 2001},
		Event{T: EvPush, TS: steadyStart + 210, Logical: lid, Sender: 2002, Recipient: 2001},
		Event{T: EvPush, TS: steadyStart + 220, Logical: lid, Sender: 2002, Recipient: 2001},
	)
	st, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 1_000_000,
		SteadyStartMs: steadyStart, SteadyEndMs: steadyEnd, DeliveryDeadlineMs: deadline})
	if err != nil {
		t.Fatal(err)
	}
	if st.RawDupRate > DefaultSLO().RawDupRateMax {
		t.Fatalf("反例前置失败：全轮重复率应 ≤%f，得到 %f", DefaultSLO().RawDupRateMax, st.RawDupRate)
	}
	if st.SteadyValidRecvEvents != 3 || st.SteadyDuplicateEvents != 2 {
		t.Fatalf("稳态接收统计必须按 cohort 归属：valid=3 dup=2（唯一稳态消息的 3 次推送），得到 valid=%d dup=%d",
			st.SteadyValidRecvEvents, st.SteadyDuplicateEvents)
	}
	oc, v := JudgeOutcome(steadyJudgeInput(st, DefaultSLO()))
	if oc != OutcomeFail || !containsViolation(v, "raw_dup_rate") {
		t.Fatalf("预热延迟送达不得稀释稳态重复率：应 FAIL(raw_dup_rate)，得到 %s %v", oc, v)
	}
}

// 边界：稳态消息首达在 steadyEnd 前、重复在 steadyEnd 后但早于 DeliveryDeadline——
// 接收统计延续至截止，应计 1/2；截止后另列。
func TestReconSteadyDupPastSteadyEndUntilDeadline(t *testing.T) {
	base := int64(20_000_000)
	steadyStart := base + 1000
	steadyEnd := steadyStart + 10_000
	deadline := steadyEnd + 60_000
	lid := LogicalID("runT", 0, 1)
	evs := []Event{
		Event{T: EvSched, TS: steadyStart, Logical: lid},
		Event{T: EvStart, TS: steadyStart + 1, Logical: lid, Sender: 2001, Recipient: 2002},
		Event{T: EvWire, TS: steadyStart + 2, Logical: lid},
		Event{T: EvConfirm, TS: steadyStart + 10, Logical: lid},
		Event{T: EvPush, TS: steadyStart + 100, Logical: lid, Sender: 2001, Recipient: 2002},
		Event{T: EvPush, TS: steadyEnd + 10, Logical: lid, Sender: 2001, Recipient: 2002}, // 稳态窗后、截止前
	}
	st, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 1_000_000,
		SteadyStartMs: steadyStart, SteadyEndMs: steadyEnd, DeliveryDeadlineMs: deadline})
	if err != nil {
		t.Fatal(err)
	}
	if st.SteadyValidRecvEvents != 2 || st.SteadyDuplicateEvents != 1 {
		t.Fatalf("接收统计应延续至 DeliveryDeadline：valid=2 dup=1（率 1/2），得到 valid=%d dup=%d",
			st.SteadyValidRecvEvents, st.SteadyDuplicateEvents)
	}
	// 截止后推送：另列不计入
	evs2 := append(append([]Event(nil), evs...),
		Event{T: EvPush, TS: deadline + 5, Logical: lid, Sender: 2001, Recipient: 2002})
	st2, err := Reconcile(evs2, c2CModel(), ReconOptions{MaxEvents: 1_000_000,
		SteadyStartMs: steadyStart, SteadyEndMs: steadyEnd, DeliveryDeadlineMs: deadline})
	if err != nil {
		t.Fatal(err)
	}
	if st2.SteadyValidRecvEvents != 2 || st2.SteadyDuplicateEvents != 1 {
		t.Fatalf("截止后推送不得计入稳态率：valid=2 dup=1，得到 %d/%d", st2.SteadyValidRecvEvents, st2.SteadyDuplicateEvents)
	}
	if st2.PostDeadlineRecvEvents != 1 {
		t.Fatalf("截止后接收应另列 PostDeadlineRecvEvents=1，得到 %d", st2.PostDeadlineRecvEvents)
	}
}

// 零分母不回退：稳态 cohort 无接收事件时，全轮重复率不得作为验收依据。
func TestJudgeNoDupFallbackToWholeRunAtZeroDenominator(t *testing.T) {
	base := int64(30_000_000)
	steadyStart := base + 20_000
	steadyEnd := steadyStart + 10_000
	deadline := steadyEnd + 60_000
	var evs []Event
	// 预热 1 条消息推送 2 次（全轮重复率 1/2，远超阈值）
	lidW := LogicalID("runT", 0, 1)
	evs = append(evs,
		Event{T: EvSched, TS: base, Logical: lidW},
		Event{T: EvStart, TS: base + 1, Logical: lidW, Sender: 2001, Recipient: 2002},
		Event{T: EvWire, TS: base + 2, Logical: lidW},
		Event{T: EvConfirm, TS: base + 10, Logical: lidW},
		Event{T: EvPush, TS: base + 20, Logical: lidW, Sender: 2001, Recipient: 2002},
		Event{T: EvPush, TS: base + 30, Logical: lidW, Sender: 2001, Recipient: 2002},
	)
	// 稳态 1 条：确认但零接收（missing 另判，不构成重复率样本）
	lidS := LogicalID("runT", 1, 10001)
	evs = append(evs,
		Event{T: EvSched, TS: steadyStart, Logical: lidS},
		Event{T: EvStart, TS: steadyStart + 1, Logical: lidS, Sender: 2002, Recipient: 2001},
		Event{T: EvWire, TS: steadyStart + 2, Logical: lidS},
		Event{T: EvConfirm, TS: steadyStart + 10, Logical: lidS},
	)
	st, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 1_000_000,
		SteadyStartMs: steadyStart, SteadyEndMs: steadyEnd, DeliveryDeadlineMs: deadline})
	if err != nil {
		t.Fatal(err)
	}
	if st.SteadyValidRecvEvents != 0 {
		t.Fatalf("前置：稳态 cohort 应无接收事件，得到 %d", st.SteadyValidRecvEvents)
	}
	oc, v := JudgeOutcome(steadyJudgeInput(st, DefaultSLO()))
	if containsViolation(v, "raw_dup_rate") {
		t.Fatalf("稳态零分母不得回退全轮重复率（预热 1/2 不得判稳态违规）：得到 %s %v", oc, v)
	}
	if oc != OutcomeFail || !containsViolation(v, "final_missing") {
		t.Fatalf("缺失应另判 final_missing，得到 %s %v", oc, v)
	}
}

// ---- R2-7：真实首次 push 选择（按 TS+持久化 Seq，与回放顺序无关） ----

// 真实首达 seq1@100、seq2@200、seq1 重推@300；回放顺序打乱为 [300, 200, 100]：
// 重复=1、回退=0、首达延迟按 @100 计——不得因回放顺序错记回退或换首达。
func TestReconFirstArrivalByRealTimeNotReplayOrder(t *testing.T) {
	base := int64(40_000_000)
	mk := func(seq int, at int64, evSeq int64) Event {
		lid := LogicalID("runT", 0, seq)
		return Event{Seq: evSeq, T: EvPush, TS: at, Logical: lid, Sender: 2001, Recipient: 2002}
	}
	// 顺序回放与两种打乱顺序，结果必须一致
	orders := [][]Event{
		{mk(1, base+100, 1), mk(2, base+200, 2), mk(1, base+300, 3)},
		{mk(1, base+300, 3), mk(2, base+200, 2), mk(1, base+100, 1)},
		{mk(2, base+200, 2), mk(1, base+100, 1), mk(1, base+300, 3)},
	}
	for i, pushes := range orders {
		var evs []Event
		for _, seq := range []int{1, 2} {
			at := base + int64(seq)*100
			lid := LogicalID("runT", 0, seq)
			evs = append(evs,
				Event{T: EvSched, TS: at - 50, Logical: lid},
				Event{T: EvStart, TS: at - 49, Logical: lid, Sender: 2001, Recipient: 2002},
				Event{T: EvWire, TS: at - 48, Logical: lid},
				Event{T: EvConfirm, TS: at - 40, Logical: lid},
			)
		}
		evs = append(evs, pushes...)
		st, err := Reconcile(evs, c2CModel(), ReconOptions{MaxEvents: 100000})
		if err != nil {
			t.Fatal(err)
		}
		if st.DuplicateEvents != 1 || st.UniqueReceived != 2 {
			t.Fatalf("顺序 %d：重复 1/唯一 2 不随回放顺序改变，得到 dup=%d unique=%d", i, st.DuplicateEvents, st.UniqueReceived)
		}
		if st.ReorderEvents != 0 {
			t.Fatalf("顺序 %d：真实首达序 seq1@100→seq2@200 无回退，得到 %d（首达被回放顺序污染）", i, st.ReorderEvents)
		}
		if st.DeliveryP99Ms == nil || *st.DeliveryP99Ms != 49 { // start=at-49，首达=at → 49；若误选 @300 则 249
			t.Fatalf("顺序 %d：首达延迟必须按真实首达 @100/@200 计（P99=49），得到 %v", i, st.DeliveryP99Ms)
		}
	}
}

// ---- R2-4/R2-6 测试基建：可控 fake net.Conn（写阻塞/下行注入均确定性） ----

type fakeNetConn struct {
	closeCh     chan struct{}
	closeOnce   sync.Once
	readCh      chan []byte   // 测试注入下行帧（含自动握手响应）
	blockWrite  chan struct{} // 非 nil：握手后的业务写阻塞（关闭解除）
	wroteCh     chan struct{} // 每次业务写拷贝完成发信号
	handshake   sync.Once
	enteredClose chan struct{} // 每次 Close 进入发信号（R3-2 Done 发布顺序测试）
	releaseClose chan struct{} // 非 nil：Close 在此阻塞直到释放
	mu          sync.Mutex
	written     [][]byte // [0]=握手请求，[1+]=业务帧
}

func newFakeNetConn(blockWrite bool) *fakeNetConn {
	f := &fakeNetConn{closeCh: make(chan struct{}), readCh: make(chan []byte, 16),
		wroteCh: make(chan struct{}, 64), enteredClose: make(chan struct{}, 1)}
	if blockWrite {
		f.blockWrite = make(chan struct{})
	}
	return f
}

// setBlockClose 使底层 Close 阻塞到 releaseClose（R3-2：验证 Done 不提前发布）。
func (f *fakeNetConn) setBlockClose() { f.releaseClose = make(chan struct{}) }
func (f *fakeNetConn) releaseCloseFn() {
	f.mu.Lock()
	rc := f.releaseClose
	f.mu.Unlock()
	if rc != nil {
		close(rc)
	}
}

func (f *fakeNetConn) releaseWrite() {
	f.mu.Lock()
	bw := f.blockWrite
	f.mu.Unlock()
	if bw != nil {
		close(bw)
	}
}

// frame 返回第 i 次写出内容（0=握手请求，1=首帧业务数据）。
func (f *fakeNetConn) frame(i int) []byte {
	f.mu.Lock()
	defer f.mu.Unlock()
	if i >= len(f.written) {
		return nil
	}
	return f.written[i]
}

func (f *fakeNetConn) writeCount() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return len(f.written)
}

func (f *fakeNetConn) Read(p []byte) (int, error) {
	select {
	case b := <-f.readCh:
		return copy(p, b), nil
	case <-f.closeCh:
		return 0, net.ErrClosed
	}
}

func (f *fakeNetConn) Write(p []byte) (int, error) {
	f.mu.Lock()
	f.written = append(f.written, append([]byte(nil), p...))
	idx := len(f.written) - 1
	bw := f.blockWrite
	f.mu.Unlock()
	if idx == 0 {
		f.handshake.Do(func() { f.respondHandshake(p) })
	} else {
		select {
		case f.wroteCh <- struct{}{}:
		default:
		}
		if bw != nil {
			select {
			case <-bw:
			case <-f.closeCh:
				return 0, net.ErrClosed
			}
		}
	}
	return len(p), nil
}

// respondHandshake 自动回 101（计算 Sec-WebSocket-Accept），使 NewClient 构造可完成。
func (f *fakeNetConn) respondHandshake(req []byte) {
	s := string(req)
	const keyHdr = "Sec-WebSocket-Key: "
	i := strings.Index(s, keyHdr)
	if i < 0 {
		return
	}
	rest := s[i+len(keyHdr):]
	key := rest[:strings.Index(rest, "\r\n")]
	h := sha1.Sum([]byte(key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"))
	resp := "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " +
		base64.StdEncoding.EncodeToString(h[:]) + "\r\n\r\n"
	f.readCh <- []byte(resp)
}

func (f *fakeNetConn) Close() error {
	select {
	case f.enteredClose <- struct{}{}:
	default:
	}
	if f.releaseClose != nil {
		<-f.releaseClose
	}
	f.closeOnce.Do(func() { close(f.closeCh) })
	return nil
}
func (f *fakeNetConn) LocalAddr() net.Addr                { return &net.TCPAddr{} }
func (f *fakeNetConn) RemoteAddr() net.Addr               { return &net.TCPAddr{} }
func (f *fakeNetConn) SetDeadline(t time.Time) error      { return nil }
func (f *fakeNetConn) SetReadDeadline(t time.Time) error  { return nil }
func (f *fakeNetConn) SetWriteDeadline(t time.Time) error { return nil }

func testWSClientOverFakeConn(t *testing.T, blockWrite bool) (*WSClient, *fakeNetConn) {
	t.Helper()
	f := newFakeNetConn(blockWrite)
	u, _ := url.Parse("ws://fake.local/websocket?userId=2001")
	wconn, _, err := websocket.NewClient(f, u, nil, 1024, 1024)
	if err != nil {
		t.Fatal(err)
	}
	return newWSClientWithConn(wconn, 2001), f
}

// waitFor 轮询确定性条件（非 sleep 概率碰运气）。
func waitFor(t *testing.T, limit time.Duration, cond func() bool, what string) {
	t.Helper()
	deadline := time.Now().Add(limit)
	for time.Now().Before(deadline) {
		if cond() {
			return
		}
		time.Sleep(2 * time.Millisecond)
	}
	t.Fatalf("等待条件超时: %s", what)
}

// serverAckFrame 构造服务端→客户端的 C2C 确认响应帧（code=1∧status=1），封装为 WS 服务器帧。
func serverAckFrame(t *testing.T, clientMsgId []byte, msgID uint64, to uint64) []byte {
	t.Helper()
	ack, err := proto.Marshal(&pb.C2CAckReq{ClientMsgId: clientMsgId, MsgId: msgID, To: to, Status: 1})
	if err != nil {
		t.Fatal(err)
	}
	frame, err := proto.Marshal(&pb.ImProtoResponse{Type: pb.MsgType_C2C_ACK, Payload: ack, Code: 1})
	if err != nil {
		t.Fatal(err)
	}
	return wsServerFrame(frame)
}

// wsServerFrame 封装 WS 服务器→客户端二进制帧（不掩码；小帧 <126）。
func wsServerFrame(payload []byte) []byte {
	return append([]byte{0x82, byte(len(payload))}, payload...)
}

// R2-4：ACK 在写出仍阻塞期间到达（先于旧实现的定时器武装点）——
// 解析必须停止已武装的定时器；写完成收尾后不得再武装活到超时的新定时器。
func TestC2CAckDuringBlockedWriteStopsTimer(t *testing.T) {
	c, f := testWSClientOverFakeConn(t, true)
	el, _ := NewEventLog(t.TempDir(), EventLogOptions{ChanSize: 4096})
	col := NewCollector(el, 1<<16)
	c.SetSink(col)
	done := make(chan C2CSendResult, 1)
	go c.SendC2CAsync(2002, "hello", "runT2:0:1", 10*time.Second, func(r C2CSendResult) { done <- r })

	select {
	case <-f.wroteCh:
	case <-time.After(2 * time.Second):
		t.Fatal("发送帧未写出（写阻塞前置失败）")
	}
	// 写仍阻塞：clientMsgId 从在途表读取（conn 层上行帧带 WS 掩码，不可直接解析）
	c.pendingMu.Lock()
	var hexKey string
	for k := range c.pending {
		hexKey = k
	}
	c.pendingMu.Unlock()
	if hexKey == "" {
		t.Fatal("在途表为空：发送未注册")
	}
	rawID, err := hex.DecodeString(hexKey)
	if err != nil {
		t.Fatal(err)
	}
	// 写仍阻塞时注入确认 ACK（此刻旧实现尚未武装定时器）
	f.readCh <- serverAckFrame(t, rawID, 77, uint64(c.UserID()))
	select {
	case r := <-done:
		if r.Outcome != "confirmed" {
			t.Fatalf("应确认，得到 %s", r.Outcome)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("阻塞写期间注入的 ACK 未被解析")
	}
	if got := c.UnstoppedWaitTimers(); got != 0 {
		t.Fatalf("ACK 解析后不得留有未停止定时器，得到 %d", got)
	}
	// 解除写阻塞；发送流程收尾后不得出现新的未停定时器
	f.releaseWrite()
	waitFor(t, 2*time.Second, func() bool { return col.Get(EvWire) == 1 }, "EvWire 落盘")
	if got := c.UnstoppedWaitTimers(); got != 0 {
		t.Fatalf("写完成收尾后不得武装新的未停定时器（旧顺序写后才武装、活到 10s 超时），得到 %d", got)
	}
	if c.PendingCount() != 0 {
		t.Fatal("在途表应清空")
	}
	c.Close()
	if got := c.UnstoppedWaitTimers(); got != 0 {
		t.Fatalf("Close 后必须可证明全部等待定时器已停止，得到 %d", got)
	}
}

// R2-4：群 type=7 响应在写出阻塞期间到达——同样恰一次终结。
func TestGroupRespDuringBlockedWriteStopsTimer(t *testing.T) {
	c, f := testWSClientOverFakeConn(t, true)
	el, _ := NewEventLog(t.TempDir(), EventLogOptions{ChanSize: 4096})
	col := NewCollector(el, 1<<16)
	c.SetSink(col)
	done := make(chan GroupSendResult, 1)
	go c.SendGroupAsync(9000000001, "m1", "runT2:0:1", 10*time.Second, func(r GroupSendResult) { done <- r })

	select {
	case <-f.wroteCh:
	case <-time.After(2 * time.Second):
		t.Fatal("群发送帧未写出")
	}
	resp, err := proto.Marshal(&pb.ImProtoResponse{Type: pb.MsgType_GROUP_SEND, Code: 1})
	if err != nil {
		t.Fatal(err)
	}
	f.readCh <- wsServerFrame(resp)
	select {
	case r := <-done:
		if r.Outcome != "confirmed" {
			t.Fatalf("应确认，得到 %s", r.Outcome)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("阻塞写期间注入的 type=7 响应未被解析")
	}
	if got := c.UnstoppedWaitTimers(); got != 0 {
		t.Fatalf("群等待解析后不得留有未停止定时器，得到 %d", got)
	}
	f.releaseWrite()
	waitFor(t, 2*time.Second, func() bool { return col.Get(EvWire) == 1 }, "EvWire 落盘")
	if got := c.UnstoppedWaitTimers(); got != 0 {
		t.Fatalf("写完成收尾后不得武装新的未停群定时器，得到 %d", got)
	}
	c.Close()
	if got := c.UnstoppedWaitTimers(); got != 0 {
		t.Fatalf("Close 后必须可证明全部等待定时器已停止，得到 %d", got)
	}
}

// R2-6：阻塞写必须被 Close 立即打断（不等 5s 写期限）——ch08 批 E G2 后写出在
// writer goroutine，Close 关闭底层 conn 使 WriteMessage 立即出错，writer 随之退出，
// Close（等 wg）毫秒级返回；在途等待由 failAllPending 收口。
func TestBlockedWriteInterruptedByClose(t *testing.T) {
	c, f := testWSClientOverFakeConn(t, true)
	frame, _, _, err := BuildC2CSendFrame(2001, 2002, "x")
	if err != nil {
		t.Fatal(err)
	}
	if !c.enqueueOutbox(outFrame{data: frame, kind: ofC2CSend, frameBytes: len(frame)}) {
		t.Fatal("出站队列入队应成功")
	}
	select {
	case <-f.wroteCh:
	case <-time.After(2 * time.Second):
		t.Fatal("写未进入阻塞")
	}
	start := time.Now()
	c.Close()
	if elapsed := time.Since(start); elapsed > 1500*time.Millisecond {
		t.Fatalf("打断应毫秒级完成，实际 %v", elapsed)
	}
}

// ---- R2-3：窗口与连接统计口径 ----

// 两窗统计：Started 必须与 Scheduled 同为窗口差值（旧实现第二窗 started 显示累计 200）。
func TestRunnerWindowFieldsPerWindowDiff(t *testing.T) {
	origWindow := windowInterval
	windowInterval = 300 * time.Millisecond // 仅测试缩短（生产行为仍 10s）
	t.Cleanup(func() { windowInterval = origWindow })

	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "m1", 2)
	prof.MessageRatePerSec = 10
	prof.Warmup = 0
	prof.Steady = 1 * time.Second
	prof.Drain = 100 * time.Millisecond
	prof.AccountsFile = writeAccounts(t, 2)
	rep, err := RunScenario(context.Background(), prof, "run-win-diff", fakeLoginDeps(fc), nil)
	if err != nil {
		t.Fatal(err)
	}
	if rep.Outcome != OutcomePass {
		t.Fatalf("健康假集群应 PASS，得到 %s %v", rep.Outcome, rep.Violations)
	}
	// 读取 windows.jsonl（runner 在线窗口行）
	data, err := os.ReadFile(filepath.Join(prof.ResultsDir, "run-win-diff", "windows.jsonl"))
	if err != nil {
		t.Fatal(err)
	}
	lines := strings.Split(strings.TrimSpace(string(data)), "\n")
	if len(lines) < 2 {
		t.Fatalf("steady=1s/窗口 300ms 应至少 2 行窗口，得到 %d 行", len(lines))
	}
	for i, ln := range lines {
		var w struct {
			Scheduled int64 `json:"scheduled"`
			Started   int64 `json:"started"`
		}
		if err := json.Unmarshal([]byte(ln), &w); err != nil {
			t.Fatal(err)
		}
		if w.Started > w.Scheduled {
			t.Fatalf("第 %d 窗 Started(%d) 不得为累计值超过窗口 Scheduled(%d)——必须同为窗口差值",
				i+1, w.Started, w.Scheduled)
		}
	}
}

// 登录尝试=实际调用次数：在第二次登录内部取消，报告必须精确等于2且小于计划连接数。
func TestRunnerLoginAttemptsActualCalls(t *testing.T) {
	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "c1", 4)
	prof.Steady = 2 * time.Second
	prof.Drain = 100 * time.Millisecond
	prof.CleanupTimeout = 2 * time.Second
	prof.AccountsFile = writeAccounts(t, 4)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	secondEntered := make(chan struct{})
	cancelDone := make(chan struct{})
	go func() {
		defer close(cancelDone)
		select {
		case <-secondEntered:
			cancel()
		case <-ctx.Done():
		}
	}()
	var calls atomic.Int64
	deps := fakeLoginDeps(fc)
	orig := deps.Login
	deps.Login = func(ctx context.Context, u, p string) (*LoginResult, error) {
		if calls.Add(1) == 2 {
			close(secondEntered)
			<-ctx.Done()
			return nil, ctx.Err()
		}
		return orig(ctx, u, p)
	}
	rep, err := RunScenario(ctx, prof, "run-login-count", deps, nil)
	cancel()
	<-cancelDone
	if err != nil {
		t.Fatal(err)
	}
	if calls.Load() != 2 || rep.Conn.LoginAttempts != calls.Load() {
		t.Fatalf("LoginAttempts 必须等于实际登录调用 %d，得到 %d（不得用计划连接数）", calls.Load(), rep.Conn.LoginAttempts)
	}
	if rep.Conn.LoginAttempts >= int64(prof.Connections) {
		t.Fatalf("第二次登录取消后尝试数应 < 计划 %d，得到 %d", prof.Connections, rep.Conn.LoginAttempts)
	}
	if rep.Outcome != OutcomeAborted {
		t.Fatalf("第二次登录取消后应ABORTED，得到%s", rep.Outcome)
	}
}

// 异常断开来自实际事件：远端掉线必须计入 AbnormalDisconnects（旧实现固定 0）。
func TestRunnerAbnormalDisconnectsCounted(t *testing.T) {
	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "m1", 4)
	prof.AccountsFile = writeAccounts(t, 4)
	go func() {
		time.Sleep(500 * time.Millisecond)
		fc.dropUID(2003)
	}()
	rep, err := RunScenario(context.Background(), prof, "run-abnormal-count", fakeLoginDeps(fc), nil)
	if err != nil {
		t.Fatal(err)
	}
	if rep.Conn.AbnormalDisconnects < 1 {
		t.Fatalf("远端断开必须计入 AbnormalDisconnects（实际断开事件），得到 %d", rep.Conn.AbnormalDisconnects)
	}
}

// ---- R2-6：停止信号取消执行（慢登录/拨号期间的 SIGTERM、握手读打断） ----

// 慢登录期间的 SIGTERM：runCtx 被桥接取消 → 阻塞登录（等待 ctx 的 fake）及时返回 → ABORTED。
func TestRunnerSigtermCancelsSlowLogin(t *testing.T) {
	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "c1", 4)
	prof.Steady = 5 * time.Second
	prof.Drain = 100 * time.Millisecond
	prof.AccountsFile = writeAccounts(t, 4)
	deps := fakeLoginDeps(fc)
	deps.Login = func(ctx context.Context, username, password string) (*LoginResult, error) {
		<-ctx.Done() // 慢登录：只认 ctx 取消（SIGTERM 必须经 runCtx 桥接才能打断）
		return nil, ctx.Err()
	}
	sigCh := make(chan struct{}, 1)
	go func() {
		time.Sleep(300 * time.Millisecond)
		close(sigCh)
	}()
	start := time.Now()
	rep, err := RunScenario(context.Background(), prof, "run-sig-slow-login", deps, sigCh)
	if err != nil {
		t.Fatal(err)
	}
	if elapsed := time.Since(start); elapsed > 5*time.Second {
		t.Fatalf("SIGTERM 应及时取消慢登录，实际 %v", elapsed)
	}
	if rep.StopReason != StopSigterm || rep.Outcome != OutcomeAborted {
		t.Fatalf("SIGTERM 应 stop=sigterm/ABORTED，得到 %s/%s", rep.StopReason, rep.Outcome)
	}
}

// startStallListener 本地假服务：接受 TCP 但从不返回 101（握手读挂起反例）。
func startStallListener(t *testing.T) string {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			_ = c // 接受连接但不响应：客户端握手读挂起
		}
	}()
	return ln.Addr().String()
}

// 握手读打断：ctx 取消后拨号必须立即失败（不等 10s 握手上界）且资源回收。
func TestDialHandshakeInterruptedByCancel(t *testing.T) {
	addr := startStallListener(t)
	ctx, cancel := context.WithCancel(context.Background())
	go func() {
		time.Sleep(200 * time.Millisecond)
		cancel()
	}()
	start := time.Now()
	c, err := NewWSClientContext(ctx, addr, 2001, "tok", nil)
	elapsed := time.Since(start)
	if err == nil {
		c.Close()
		t.Fatal("假服务不响应握手，拨号不应成功")
	}
	if elapsed > 3*time.Second {
		t.Fatalf("ctx 取消必须打断已建连的握手读（gorilla 默认只等 10s 握手超时），实际 %v", elapsed)
	}
}

// 慢拨号（握手挂起）期间的 SIGTERM：运行层同样被及时取消。
func TestRunnerSigtermCancelsStalledDial(t *testing.T) {
	addr := startStallListener(t)
	prof := testProfile(t, "c1", 2)
	prof.Steady = 5 * time.Second
	prof.Drain = 100 * time.Millisecond
	prof.AccountsFile = writeAccounts(t, 2)
	prof.Target = addr // 非白名单地址仅在 fake 直连用（不走 ValidatePolicy：结构体直构）
	deps := RunnerDeps{
		Login: func(ctx context.Context, u, p string) (*LoginResult, error) {
			return &LoginResult{Token: "t", UID: 2001}, nil
		},
		Dial: func(ctx context.Context, target string, uid int64, token string) (*WSClient, error) {
			return NewWSClientContext(ctx, target, uid, token, nil)
		},
	}
	sigCh := make(chan struct{}, 1)
	go func() {
		time.Sleep(300 * time.Millisecond)
		close(sigCh)
	}()
	start := time.Now()
	rep, err := RunScenario(context.Background(), prof, "run-sig-slow-dial", deps, sigCh)
	if err != nil {
		t.Fatal(err)
	}
	if elapsed := time.Since(start); elapsed > 5*time.Second {
		t.Fatalf("SIGTERM 应及时取消挂起的握手（不等 10s），实际 %v", elapsed)
	}
	if rep.StopReason != StopSigterm || rep.Outcome != OutcomeAborted {
		t.Fatalf("应 stop=sigterm/ABORTED，得到 %s/%s", rep.StopReason, rep.Outcome)
	}
}
