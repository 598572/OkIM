package internal

import (
	"fmt"
	"testing"

	pb "im-stress-test/internal/proto"

	"google.golang.org/protobuf/proto"
)

// C2C 请求编码（执行单 §6 必测项）——与服务端 message_service.proto 逐字段对照
func TestBuildC2CSendFrameMatchesContract(t *testing.T) {
	frame, clientMsgId, key, err := BuildC2CSendFrame(1966369607918948352, 1988484031183061064, "ch08 smoke")
	if err != nil {
		t.Fatal(err)
	}
	req, err := ParseResponse(frame) // ImProtoRequest 解析（C2C 上行与服务端响应同构，可直接复用解析器）
	if err != nil {
		t.Fatal(err)
	}
	if req.GetType() != pb.MsgType_C2C_SEND {
		t.Fatalf("type 应为 C2C_SEND: %v", req.GetType())
	}
	send := &pb.C2CSendReq{}
	if err := proto.Unmarshal(req.GetPayload(), send); err != nil {
		t.Fatal(err)
	}
	if len(send.GetClientMsgId()) != 16 {
		t.Fatalf("clientMsgId 应 16 字节，得到 %d", len(send.GetClientMsgId()))
	}
	if fmt.Sprintf("%x", send.GetClientMsgId()) != key {
		t.Fatal("返回的 hex key 应与帧内 clientMsgId 一致（ACK 匹配依据）")
	}
	if string(send.GetClientMsgId()) != string(clientMsgId) {
		t.Fatal("clientMsgId 字节应一致")
	}
	if send.GetMsgId() != 0 {
		t.Fatal("上行 msgId 应为 0（服务端补雪花）")
	}
	if send.GetFrom() != 1966369607918948352 || send.GetTo() != 1988484031183061064 {
		t.Fatalf("from/to 不符: %d -> %d", send.GetFrom(), send.GetTo())
	}
	if send.GetFormat() != 1 || send.GetContent() != "ch08 smoke" {
		t.Fatalf("format/content 不符: format=%d content=%s", send.GetFormat(), send.GetContent())
	}
	if send.GetTime() == 0 {
		t.Fatal("time 不应为 0")
	}
}

func TestClientMsgIdUnique(t *testing.T) {
	seen := map[string]bool{}
	for i := 0; i < 1000; i++ {
		_, key := NewClientMsgId()
		if seen[key] {
			t.Fatalf("clientMsgId 重复: %s", key)
		}
		seen[key] = true
	}
}

// 服务端 ACK 识别（执行单 §6 必测项）：status==1 且 clientMsgId 匹配
func TestServerAckKeyMatch(t *testing.T) {
	_, _, key, err := BuildC2CSendFrame(1, 2, "x")
	if err != nil {
		t.Fatal(err)
	}
	// 服务端下行封装（MessageServiceGrpcImpl.responseServerAck2Client 同构）：type=C2C_ACK + C2CAckReq{status=1}
	ackFrame := buildServerAckFrame(t, mustHexDecode(t, key), 1)
	resp, err := ParseResponse(ackFrame)
	if err != nil {
		t.Fatal(err)
	}
	if resp.GetType() != pb.MsgType_C2C_ACK {
		t.Fatalf("type 应为 C2C_ACK: %v", resp.GetType())
	}
	ack, err := ParseC2CAck(resp)
	if err != nil {
		t.Fatal(err)
	}
	// handleServerAck 的匹配逻辑即：hex(clientMsgId) == pending key 且 status==1
	if fmt.Sprintf("%x", ack.GetClientMsgId()) != key {
		t.Fatal("ACK 的 clientMsgId 应与发送方 pending key 匹配")
	}
	if ack.GetStatus() != AckStatusServerReceived {
		t.Fatalf("服务端 ACK 的 status 应为 1: %d", ack.GetStatus())
	}
	// status==3（对方接收回执）不参与匹配
	ack3 := buildServerAckFrame(t, mustHexDecode(t, key), AckStatusDelivered)
	resp3, _ := ParseResponse(ack3)
	ack3Parsed, _ := ParseC2CAck(resp3)
	if ack3Parsed.GetStatus() == AckStatusServerReceived {
		t.Fatal("status=3 不应被识别为服务端 ACK")
	}
}

// 接收推送与客户端 ACK 编码（执行单 §6 必测项）：from/to 对调 + status=3
func TestBuildC2CAckFrameSwapsFromTo(t *testing.T) {
	pushClientMsgId, _ := NewClientMsgId()
	push := &pb.C2CMsgPush{
		ClientMsgId: pushClientMsgId,
		MsgId:       777666555,
		From:        111, // 原发送方
		To:          222, // 接收方（自己）
		Content:     "hello",
	}
	pushPayload, _ := proto.Marshal(push)
	resp, _ := ParseResponse(mustProtoMarshal(t, &pb.ImProtoResponse{
		Type:    pb.MsgType_C2C_MSG_PUSH,
		Payload: pushPayload,
		Code:    1,
	}))
	parsed, err := ParseC2CPush(resp)
	if err != nil {
		t.Fatal(err)
	}

	frame, err := BuildC2CAckFrame(parsed.GetClientMsgId(), parsed.GetMsgId(), parsed.GetTo(), parsed.GetFrom())
	if err != nil {
		t.Fatal(err)
	}
	req, err := ParseResponse(frame)
	if err != nil {
		t.Fatal(err)
	}
	if req.GetType() != pb.MsgType_C2C_ACK {
		t.Fatalf("ACK 帧 type 应为 C2C_ACK: %v", req.GetType())
	}
	ack, err := ParseC2CAck(req)
	if err != nil {
		t.Fatal(err)
	}
	// SDK _sendSmartAck 契约：from=自己(推送的 to=222)，to=原发送方(推送的 from=111)，status=3
	if ack.GetFrom() != 222 || ack.GetTo() != 111 {
		t.Fatalf("ACK from/to 应与推送对调: got from=%d to=%d", ack.GetFrom(), ack.GetTo())
	}
	if ack.GetStatus() != AckStatusDelivered {
		t.Fatalf("ACK status 应为 3: %d", ack.GetStatus())
	}
	if ack.GetMsgId() != 777666555 {
		t.Fatalf("ACK msgId 应回显推送 msgId: %d", ack.GetMsgId())
	}
	if fmt.Sprintf("%x", ack.GetClientMsgId()) != fmt.Sprintf("%x", pushClientMsgId) {
		t.Fatal("ACK clientMsgId 应回显推送 clientMsgId")
	}
}

// 在线收件人配对（执行单 §6 必测项）：SmokePair 不变式
func TestSmokePairInvariants(t *testing.T) {
	if SmokePair(0, 1) != -1 {
		t.Fatal("n=1 无配对应返回 -1")
	}
	for n := 2; n <= 100; n++ {
		covered := map[int]bool{}
		for i := 0; i < n; i++ {
			p := SmokePair(i, n)
			if p == i {
				t.Fatalf("n=%d 发送方 %d 配到了自己", n, i)
			}
			if p < 0 || p >= n {
				t.Fatalf("n=%d 配对越界: %d", n, p)
			}
			covered[p] = true
		}
		if len(covered) != n {
			t.Fatalf("n=%d 所有连接都应被配对覆盖（无孤儿收件人），覆盖 %d", n, len(covered))
		}
	}
}

// ---- 测试辅助 ----

func buildServerAckFrame(t *testing.T, clientMsgId []byte, status int32) []byte {
	t.Helper()
	ack := &pb.C2CAckReq{
		ClientMsgId: clientMsgId,
		MsgId:       999888777,
		From:        0, // MessageServiceGrpcImpl：ACK 场景 from=0
		To:          1966369607918948352,
		Status:      status,
	}
	payload, _ := proto.Marshal(ack)
	return mustProtoMarshal(t, &pb.ImProtoResponse{
		Type:    pb.MsgType_C2C_ACK,
		Payload: payload,
		Code:    1,
	})
}

func mustProtoMarshal(t *testing.T, m proto.Message) []byte {
	t.Helper()
	b, err := proto.Marshal(m)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func mustHexDecode(t *testing.T, hexStr string) []byte {
	t.Helper()
	if len(hexStr)%2 != 0 {
		t.Fatal("hex 长度应为偶数")
	}
	b := make([]byte, len(hexStr)/2)
	for i := 0; i < len(b); i++ {
		if _, err := fmt.Sscanf(hexStr[i*2:i*2+2], "%02x", &b[i]); err != nil {
			t.Fatal(err)
		}
	}
	return b
}
