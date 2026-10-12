package internal

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	pb "im-stress-test/internal/proto"

	"github.com/gorilla/websocket"
	"google.golang.org/protobuf/proto"
)

// fake IM 服务端集成测试（执行单 §6：服务端 ACK 识别 + 接收推送回客户端 ACK + 连接关闭）
// 覆盖：握手 header 契约（token/uid + URL userId 参数）、C2C 发送→服务端 ACK 匹配、
// 推送→客户端自动回 ACK(from/to 对调/status=3)、连接关闭后等待中的 ACK 失败返回。

const (
	fakeSenderUID   = int64(1966369607918948352)
	fakePeerUID     = int64(1988484031183061064)
	fakePushFrom    = uint64(111)            // 推送里的原发送方
	fakePushTo      = uint64(1966369607918948352) // 推送里的接收方（=客户端自己）
)

type fakeServer struct {
	srv         *httptest.Server
	wsURLHost   string
	gotToken    string
	gotUID      string
	recvClientAck chan *pb.C2CAckReq // 服务端收到的客户端上行 ACK
}

func newFakeIMServer(t *testing.T) *fakeServer {
	t.Helper()
	fs := &fakeServer{recvClientAck: make(chan *pb.C2CAckReq, 4)}
	mux := http.NewServeMux()
	mux.HandleFunc("/websocket", func(w http.ResponseWriter, r *http.Request) {
		fs.gotToken = r.Header.Get("token")
		fs.gotUID = r.Header.Get("uid")
		if r.URL.Query().Get("userId") == "" {
			t.Error("握手 URL 缺少 userId 参数（Nginx 粘性路由依据）")
		}

		upgrader := websocket.Upgrader{}
		conn, err := upgrader.Upgrade(w, r, nil)
		if err != nil {
			t.Errorf("upgrade 失败: %v", err)
			return
		}
		defer conn.Close()

		for {
			_, data, err := conn.ReadMessage()
			if err != nil {
				return
			}
			req, err := ParseResponse(data) // ImProtoRequest/ImProtoResponse 同构可复用解析器
			if err != nil {
				continue
			}
			switch req.GetType() {
			case pb.MsgType_C2C_SEND:
				send := &pb.C2CSendReq{}
				if err := proto.Unmarshal(req.GetPayload(), send); err != nil {
					continue
				}
				// ① 模拟服务端 ACK（MessageServiceGrpcImpl.responseServerAck2Client 同构）
				ack := &pb.C2CAckReq{
					ClientMsgId: send.GetClientMsgId(),
					MsgId:       424242,
					From:        0,
					To:          send.GetFrom(),
					Status:      AckStatusServerReceived,
				}
				payload, _ := proto.Marshal(ack)
				resp, _ := proto.Marshal(&pb.ImProtoResponse{Type: pb.MsgType_C2C_ACK, Payload: payload, Code: 1})
				_ = conn.WriteMessage(websocket.BinaryMessage, resp)

				// ② 顺带推一条消息（模拟在线投递），客户端应自动回 ACK
				pushClientMsgId, _ := NewClientMsgId()
				push := &pb.C2CMsgPush{
					ClientMsgId: pushClientMsgId,
					MsgId:       777666,
					From:        fakePushFrom,
					To:          fakePushTo,
					Content:     "push",
				}
				pushPayload, _ := proto.Marshal(push)
				pushFrame, _ := proto.Marshal(&pb.ImProtoResponse{Type: pb.MsgType_C2C_MSG_PUSH, Payload: pushPayload, Code: 1})
				_ = conn.WriteMessage(websocket.BinaryMessage, pushFrame)

			case pb.MsgType_C2C_ACK:
				ack := &pb.C2CAckReq{}
				if err := proto.Unmarshal(req.GetPayload(), ack); err == nil {
					fs.recvClientAck <- ack
				}
			}
		}
	})
	fs.srv = httptest.NewServer(mux)
	t.Cleanup(fs.srv.Close)
	fs.wsURLHost = trimHTTP(fs.srv.URL)
	return fs
}

func trimHTTP(u string) string {
	if len(u) > 7 && u[:7] == "http://" {
		return u[7:]
	}
	return u
}

func TestWSClientFullContract(t *testing.T) {
	fs := newFakeIMServer(t)

	client, err := NewWSClient(fs.wsURLHost, fakeSenderUID, "test-jwt-token", nil)
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()

	// 1. 握手 header 契约（token + uid）
	deadline := time.Now().Add(2 * time.Second)
	for fs.gotToken == "" && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	if fs.gotToken != "test-jwt-token" {
		t.Fatalf("握手应带 token header，得到 %q", fs.gotToken)
	}
	if fs.gotUID != "1966369607918948352" {
		t.Fatalf("握手应带 uid header，得到 %q", fs.gotUID)
	}

	// 2. 发送 C2C → 服务端 ACK 匹配（clientMsgId + status=1 + msgId 回传）
	res := client.SendC2CAwaitAck(fakePeerUID, "hello ch08", 3*time.Second)
	if res.Err != "" {
		t.Fatalf("服务端 ACK 应成功: %s", res.Err)
	}
	if res.MsgId != 424242 {
		t.Fatalf("ACK msgId 不符: %d", res.MsgId)
	}

	// 3. 推送到达 → 客户端自动回 ACK：from/to 与推送对调、status=3
	select {
	case ack := <-fs.recvClientAck:
		if ack.GetStatus() != AckStatusDelivered {
			t.Fatalf("客户端 ACK status 应为 3: %d", ack.GetStatus())
		}
		if ack.GetFrom() != fakePushTo || ack.GetTo() != fakePushFrom {
			t.Fatalf("ACK from/to 应与推送对调: got from=%d to=%d, want from=%d to=%d",
				ack.GetFrom(), ack.GetTo(), fakePushTo, fakePushFrom)
		}
		if ack.GetMsgId() != 777666 {
			t.Fatalf("ACK msgId 应回显推送 msgId: %d", ack.GetMsgId())
		}
	case <-time.After(3 * time.Second):
		t.Fatal("3s 内未收到客户端回的 ACK")
	}

	// 4. 此用例的服务端会回 ACK，关闭语义在 TestWSClientAckTimeout 的不回 ACK 服务端上验证
}

// 服务端不回 ACK：① 等待超时；② 连接关闭时等待中的 ACK 立即失败（不悬挂）
func TestWSClientAckTimeoutAndClose(t *testing.T) {
	mux := http.NewServeMux()
	mux.HandleFunc("/websocket", func(w http.ResponseWriter, r *http.Request) {
		upgrader := websocket.Upgrader{}
		conn, err := upgrader.Upgrade(w, r, nil)
		if err != nil {
			return
		}
		defer conn.Close()
		for {
			if _, _, err := conn.ReadMessage(); err != nil {
				return
			}
			// 故意不回 ACK
		}
	})
	srv := httptest.NewServer(mux)
	defer srv.Close()

	client, err := NewWSClient(trimHTTP(srv.URL), fakeSenderUID, "tok", nil)
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()

	// ① 超时路径
	res := client.SendC2CAwaitAck(fakePeerUID, "no-reply", 300*time.Millisecond)
	if res.Err != "server ack timeout" {
		t.Fatalf("应超时失败，得到: %+v", res)
	}

	// ② 关闭清理路径：等待中关闭连接应立即返回失败
	go func() {
		time.Sleep(150 * time.Millisecond)
		client.Close()
	}()
	res2 := client.SendC2CAwaitAck(fakePeerUID, "waiting-when-closed", 5*time.Second)
	if res2.Err == "" {
		t.Fatal("连接关闭后等待 ACK 应失败")
	}
}
