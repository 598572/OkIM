package internal

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strconv"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	pb "im-stress-test/internal/proto"

	"github.com/gorilla/websocket"
	"google.golang.org/protobuf/proto"
)

// fakeCluster 多连接假 IM：按 userId 注册连接；C2C 回 ACK(status=1)+向对端推送；
// 收到 status=3 送达 ACK 时向原发送方转发 status=3 回执；群发送广播全成员（含回显）。
type fakeCluster struct {
	host    string
	srv     *httptest.Server
	mu      sync.Mutex
	conns   map[int64]*websocket.Conn
	members []int64 // g1 广播名单
	nextMsg atomic.Uint64

	// 测试钩子：额外行为注入（如重发推送、断连）
	onC2CSend  func(fc *fakeCluster, send *pb.C2CSendReq, fromUID int64)
	onGroupSend func(fc *fakeCluster, send *pb.GroupSendReq, fromUID int64)
	// beforeC2CReply 在确认/推送发出前触发（回执早到等时序注入）
	beforeC2CReply func(fc *fakeCluster, send *pb.C2CSendReq, fromUID int64)

	uplinkMu sync.Mutex
	uplinks_ []pb.MsgType
}

func newFakeCluster(t *testing.T, members []int64) *fakeCluster {
	t.Helper()
	fc := &fakeCluster{conns: map[int64]*websocket.Conn{}, members: members}
	mux := http.NewServeMux()
	mux.HandleFunc("/websocket", func(w http.ResponseWriter, r *http.Request) {
		uid, _ := strconv.ParseInt(r.URL.Query().Get("userId"), 10, 64)
		conn, err := (&websocket.Upgrader{}).Upgrade(w, r, nil)
		if err != nil {
			return
		}
		fc.mu.Lock()
		fc.conns[uid] = conn
		fc.mu.Unlock()
		defer func() {
			fc.mu.Lock()
			delete(fc.conns, uid)
			fc.mu.Unlock()
			conn.Close()
		}()
		for {
			_, data, err := conn.ReadMessage()
			if err != nil {
				return
			}
			req := &pb.ImProtoRequest{}
			if err := proto.Unmarshal(data, req); err != nil {
				continue
			}
			fc.uplinkMu.Lock()
			fc.uplinks_ = append(fc.uplinks_, req.GetType())
			fc.uplinkMu.Unlock()
			switch req.GetType() {
			case pb.MsgType_C2C_SEND:
				s := &pb.C2CSendReq{}
				_ = proto.Unmarshal(req.GetPayload(), s)
				fc.handleC2C(s, uid)
			case pb.MsgType_GROUP_SEND:
				s := &pb.GroupSendReq{}
				_ = proto.Unmarshal(req.GetPayload(), s)
				fc.handleGroup(s, uid)
			case pb.MsgType_C2C_ACK:
				a := &pb.C2CAckReq{}
				if proto.Unmarshal(req.GetPayload(), a) == nil && a.GetStatus() == 3 {
					// 送达 ACK → 业务处理后通知原发送方（status=3 回执）
					rcpt, _ := proto.Marshal(&pb.C2CAckReq{ClientMsgId: a.GetClientMsgId(), MsgId: a.GetMsgId(), From: a.GetFrom(), To: a.GetTo(), Status: 3})
					fc.sendTo(int64(a.GetTo()), pb.MsgType_C2C_ACK, 1, rcpt)
				}
			}
		}
	})
	fc.srv = httptest.NewServer(mux)
	t.Cleanup(fc.srv.Close)
	fc.host = trimHTTP(fc.srv.URL)
	return fc
}

func (fc *fakeCluster) sendTo(uid int64, typ pb.MsgType, code int32, payload []byte) {
	frame, _ := proto.Marshal(&pb.ImProtoResponse{Type: typ, Payload: payload, Code: code})
	fc.mu.Lock()
	defer fc.mu.Unlock()
	if c, ok := fc.conns[uid]; ok {
		_ = c.WriteMessage(websocket.BinaryMessage, frame)
	}
}

func (fc *fakeCluster) handleC2C(s *pb.C2CSendReq, fromUID int64) {
	if fc.beforeC2CReply != nil {
		fc.beforeC2CReply(fc, s, fromUID)
	}
	msgID := fc.nextMsg.Add(1)
	ack, _ := proto.Marshal(&pb.C2CAckReq{ClientMsgId: s.GetClientMsgId(), MsgId: msgID, To: s.GetFrom(), Status: 1})
	fc.sendTo(fromUID, pb.MsgType_C2C_ACK, 1, ack)
	push, _ := proto.Marshal(&pb.C2CMsgPush{ClientMsgId: s.GetClientMsgId(), MsgId: msgID, From: s.GetFrom(), To: s.GetTo(), Content: s.GetContent()})
	fc.sendTo(int64(s.GetTo()), pb.MsgType_C2C_MSG_PUSH, 1, push)
	if fc.onC2CSend != nil {
		fc.onC2CSend(fc, s, fromUID)
	}
}

func (fc *fakeCluster) handleGroup(s *pb.GroupSendReq, fromUID int64) {
	msgID := fc.nextMsg.Add(1)
	fc.sendTo(fromUID, pb.MsgType_GROUP_SEND, 1, nil) // 空成功响应
	push, _ := proto.Marshal(&pb.GroupMsgPush{MsgId: msgID, From: s.GetFrom(), GroupId: s.GetGroupId(), Content: s.GetContent()})
	fc.mu.Lock()
	members := append([]int64(nil), fc.members...)
	fc.mu.Unlock()
	for _, m := range members {
		fc.sendTo(m, pb.MsgType_GROUP_MSG_PUSH, 1, push)
	}
	if fc.onGroupSend != nil {
		fc.onGroupSend(fc, s, fromUID)
	}
}

// uplinks 返回测试期间收到的上行帧类型快照。
func (fc *fakeCluster) uplinks(t *testing.T) []pb.MsgType {
	t.Helper()
	fc.uplinkMu.Lock()
	defer fc.uplinkMu.Unlock()
	return append([]pb.MsgType(nil), fc.uplinks_...)
}

// lastMsgID 最近分配的服务端消息 ID。
func (fc *fakeCluster) lastMsgID() uint64 { return fc.nextMsg.Load() }

func (fc *fakeCluster) dropUID(uid int64) {
	fc.mu.Lock()
	defer fc.mu.Unlock()
	if c, ok := fc.conns[uid]; ok {
		_ = c.Close()
		delete(fc.conns, uid)
	}
}

// fakeLoginDeps：用户名 u<N> → uid 2000+N；不发任何真实网络请求（ctx 感知，R07-2）。
func fakeLoginDeps(fc *fakeCluster, uidBase ...int64) RunnerDeps {
	base := int64(2000)
	if len(uidBase) > 0 {
		base = uidBase[0]
	}
	return RunnerDeps{
		Login: func(ctx context.Context, username, password string) (*LoginResult, error) {
			n, err := strconv.Atoi(username[1:])
			if err != nil {
				return nil, err
			}
			return &LoginResult{Token: "fake-jwt", UID: base + int64(n)}, nil
		},
		Dial: func(ctx context.Context, target string, uid int64, token string) (*WSClient, error) {
			return NewWSClientContext(ctx, fc.host, uid, token, nil)
		},
	}
}

func testProfile(t *testing.T, scenario string, conns int) *Profile {
	t.Helper()
	p := &Profile{
		SpecVersion: "1", ScenarioID: scenario, ClientModel: "delivery-only",
		Target: "192.168.1.101:8090", AuthBase: "http://192.168.1.101:8090",
		Connections: conns, RampUpPerSec: 100,
		MessageSizeBytes: 256, MessageRatePerSec: 10, RandomSeed: 20260907,
		Warmup: 0, Steady: 1 * time.Second, Drain: 300 * time.Millisecond, CleanupTimeout: 3 * time.Second,
		AckTimeout: 1 * time.Second, Heartbeat: 25 * time.Second,
		C2CPerConnInflight: 32, GroupSenders: 2,
		GroupID: 9000000001,
		ResultsDir: t.TempDir(), MaxReplayEvents: 1_000_000, MaxPlanEntries: 100_000,
		CalibrationRun: true,
		SLO: DefaultSLO(),
	}
	if scenario == "c1" {
		p.MessageRatePerSec = 0
	}
	return p
}

func writeAccounts(t *testing.T, n int) string {
	t.Helper()
	path := t.TempDir() + "/accounts.csv"
	s := "username,password\n"
	for i := 1; i <= n; i++ {
		s += "u" + strconv.Itoa(i) + ",pw\n"
	}
	if err := writeFileForTest(path, s); err != nil {
		t.Fatal(err)
	}
	return path
}

// 1. m1 全链路（假集群）：PASS、清理完成、真实对账计数
func TestRunnerM1Pass(t *testing.T) {
	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "m1", 4)
	prof.AccountsFile = writeAccounts(t, 4)
	rep, err := RunScenario(context.Background(), prof, "run-m1-test", fakeLoginDeps(fc), nil)
	if err != nil {
		t.Fatalf("运行失败: %v", err)
	}
	if rep.Outcome != OutcomePass {
		t.Fatalf("假集群健康路径应 PASS，得到 %s 违规 %v", rep.Outcome, rep.Violations)
	}
	if rep.Cleanup.PendingEmpty != true || rep.Cleanup.ConnectionsClosed != 4 {
		t.Fatalf("清理结果不符: %+v", rep.Cleanup)
	}
	if rep.Stats.Confirmed == 0 || rep.Stats.UniqueReceived == 0 {
		t.Fatalf("对账计数为空: %+v", rep.Stats)
	}
	// m1 全部发送互发：预期项 = 确认数×1
	if rep.Stats.ExpectedTotal != rep.Stats.Confirmed {
		t.Fatalf("c2c 每条确认消息预期 1 个接收: E=%d confirmed=%d", rep.Stats.ExpectedTotal, rep.Stats.Confirmed)
	}
}

// 2. c1：零消息 PASS（连接健康）；消息计数显式为 0 而非缺失
func TestRunnerC1Pass(t *testing.T) {
	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "c1", 4)
	prof.AccountsFile = writeAccounts(t, 4)
	rep, err := RunScenario(context.Background(), prof, "run-c1-test", fakeLoginDeps(fc), nil)
	if err != nil {
		t.Fatal(err)
	}
	if rep.Outcome != OutcomePass {
		t.Fatalf("c1 假集群应 PASS，得到 %s %v", rep.Outcome, rep.Violations)
	}
	if rep.Stats.Scheduled != 0 || rep.Stats.Started != 0 {
		t.Fatalf("c1 不应有业务消息: %+v", rep.Stats)
	}
	if rep.Conn.SteadyMinOnline != 4 {
		t.Fatalf("稳态最低在线应 4: %d", rep.Conn.SteadyMinOnline)
	}
}

// 3. g1：全员接收（含回显）
func TestRunnerG1Pass(t *testing.T) {
	members := []int64{3001, 3002, 3003, 3004}
	fc := newFakeCluster(t, members)
	prof := testProfile(t, "g1", 4)
	prof.AccountsFile = writeAccounts(t, 4)
	prof.groupMembers = []uint64{3001, 3002, 3003, 3004}
	prof.GroupID = 9000000001
	rep, err := RunScenario(context.Background(), prof, "run-g1-test", fakeLoginDeps(fc, 3000), nil)
	if err != nil {
		t.Fatal(err)
	}
	if rep.Outcome != OutcomePass {
		t.Fatalf("g1 假集群应 PASS，得到 %s %v", rep.Outcome, rep.Violations)
	}
	// 每条确认消息预期 4 项（3 他人 + 1 回显）
	if rep.Stats.ExpectedTotal != rep.Stats.Confirmed*4 {
		t.Fatalf("g1 每条消息应 4 预期项（含回显）: E=%d confirmed=%d", rep.Stats.ExpectedTotal, rep.Stats.Confirmed)
	}
	if rep.Stats.EchoCount != rep.Stats.Confirmed {
		t.Fatalf("每条消息应 1 回显: echo=%d confirmed=%d", rep.Stats.EchoCount, rep.Stats.Confirmed)
	}
}

// 4. F7：SIGTERM 中止 → ABORTED≠PASS、停止调度、清理完成
func TestRunnerSigtermAborted(t *testing.T) {
	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "m1", 4)
	prof.AccountsFile = writeAccounts(t, 4)
	sigCh := make(chan struct{}, 1)
	go func() {
		time.Sleep(600 * time.Millisecond) // 建连后、稳态中
		sigCh <- struct{}{}
	}()
	rep, err := RunScenario(context.Background(), prof, "run-abort-test", fakeLoginDeps(fc), sigCh)
	if err != nil {
		t.Fatal(err)
	}
	if rep.StopReason != StopSigterm || rep.Outcome != OutcomeAborted {
		t.Fatalf("SIGTERM 应 ABORTED，得到 stop=%s outcome=%s", rep.StopReason, rep.Outcome)
	}
	if !rep.Cleanup.PendingEmpty || rep.Cleanup.ConnectionsClosed != 4 {
		t.Fatalf("中止后仍须完成清理: %+v", rep.Cleanup)
	}
}

// 5. F7：远端中途断连一名成员 → 在线量如实下降、报告 FAIL 不虚报在线
func TestRunnerAbnormalDropFailsOnline(t *testing.T) {
	fc := newFakeCluster(t, nil)
	prof := testProfile(t, "m1", 4)
	prof.AccountsFile = writeAccounts(t, 4)
	go func() {
		time.Sleep(500 * time.Millisecond)
		fc.dropUID(2003) // u3 的连接被服务端断开
	}()
	rep, err := RunScenario(context.Background(), prof, "run-drop-test", fakeLoginDeps(fc), nil)
	if err != nil {
		t.Fatal(err)
	}
	if rep.Conn.SteadyMinOnline >= 4 {
		t.Fatalf("断连后稳态最低在线应 <4，得到 %d", rep.Conn.SteadyMinOnline)
	}
	if rep.Outcome == OutcomePass {
		t.Fatalf("在线量受损不得 PASS: %+v", rep.Conn)
	}
}
