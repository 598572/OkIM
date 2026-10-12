package internal

import (
	"testing"

	pb "im-stress-test/internal/proto"
	"google.golang.org/protobuf/proto"
)

// 07 §6 / 09 §1：帧分类是发送确认判定的唯一依据。
// 单聊确认三条件：type=C2C_ACK + code=1 + status=1 + clientMsgId 匹配（匹配在状态机层）。
// status=3 是送达回执，另计；code!=1 是受理 UNKNOWN；群 type=7 按 code 分成功/-1/-5 拒绝/-2 未知。

func frameOfType(t *testing.T, typ pb.MsgType, code int32, payload proto.Message) []byte {
	t.Helper()
	var raw []byte
	if payload != nil {
		raw = mustProtoMarshal(t, payload)
	}
	return mustProtoMarshal(t, &pb.ImProtoResponse{Type: typ, Payload: raw, Code: code})
}

func TestClassifyC2CConfirm(t *testing.T) {
	cmid, _ := NewClientMsgId()
	f := frameOfType(t, pb.MsgType_C2C_ACK, 1, &pb.C2CAckReq{ClientMsgId: cmid, MsgId: 42, Status: AckStatusServerReceived})
	c, err := ClassifyFrame(f)
	if err != nil {
		t.Fatal(err)
	}
	if c.Class != ClassC2CAckConfirm {
		t.Fatalf("code=1+status=1 应分类为确认，得到 %v", c.Class)
	}
	if c.C2CAck.GetMsgId() != 42 {
		t.Fatalf("应携带 msgId: %d", c.C2CAck.GetMsgId())
	}
}

func TestClassifyC2CDeliveryReceipt(t *testing.T) {
	// 09 §1：status=3 是对方送达回执——推送侧事件，不参与发送确认
	cmid, _ := NewClientMsgId()
	f := frameOfType(t, pb.MsgType_C2C_ACK, 1, &pb.C2CAckReq{ClientMsgId: cmid, MsgId: 42, Status: AckStatusDelivered})
	c, err := ClassifyFrame(f)
	if err != nil {
		t.Fatal(err)
	}
	if c.Class != ClassC2CDeliveryReceipt {
		t.Fatalf("code=1+status=3 应分类为送达回执，得到 %v", c.Class)
	}
}

func TestClassifyC2CCodeNotOneIsUnknown(t *testing.T) {
	cmid, _ := NewClientMsgId()
	for _, code := range []int32{-2, 0, 500} {
		f := frameOfType(t, pb.MsgType_C2C_ACK, code, &pb.C2CAckReq{ClientMsgId: cmid, MsgId: 42, Status: AckStatusServerReceived})
		c, err := ClassifyFrame(f)
		if err != nil {
			t.Fatal(err)
		}
		if c.Class != ClassC2CAckUnknown {
			t.Fatalf("code=%d 应分类为受理 UNKNOWN，得到 %v", code, c.Class)
		}
		if c.Code != code {
			t.Fatalf("UNKNOWN 应保留 code=%d，得到 %d", code, c.Code)
		}
	}
}

func TestClassifyC2CPushLegal(t *testing.T) {
	// 07 §2：本轮合法推送才回送达 ACK；code!=1 的推送不是合法推送
	f := frameOfType(t, pb.MsgType_C2C_MSG_PUSH, 1, &pb.C2CMsgPush{MsgId: 7, From: 1, To: 2, Content: "x"})
	c, err := ClassifyFrame(f)
	if err != nil {
		t.Fatal(err)
	}
	if c.Class != ClassC2CPush {
		t.Fatalf("code=1 推送应分类为合法推送，得到 %v", c.Class)
	}

	fBad := frameOfType(t, pb.MsgType_C2C_MSG_PUSH, -1, &pb.C2CMsgPush{MsgId: 7, Content: "x"})
	c2, err := ClassifyFrame(fBad)
	if err != nil {
		t.Fatal(err)
	}
	if c2.Class != ClassPushIllegal {
		t.Fatalf("code!=1 推送应分类为非法推送，得到 %v", c2.Class)
	}
}

func TestClassifyGroupSendResp(t *testing.T) {
	// 09 §3：成功响应 type=7 code=1 空 payload，无关联字段；-1/-5 入 MQ 前明确拒绝；-2 及其他 UNKNOWN
	cases := []struct {
		code int32
		want FrameClass
	}{
		{1, ClassGroupSendOK},
		{-1, ClassGroupSendReject},
		{-5, ClassGroupSendReject},
		{-2, ClassGroupSendUnknown},
		{0, ClassGroupSendUnknown},
		{500, ClassGroupSendUnknown},
	}
	for _, tc := range cases {
		f := frameOfType(t, pb.MsgType_GROUP_SEND, tc.code, nil)
		c, err := ClassifyFrame(f)
		if err != nil {
			t.Fatal(err)
		}
		if c.Class != tc.want {
			t.Fatalf("群响应 code=%d 应分类 %v，得到 %v", tc.code, tc.want, c.Class)
		}
	}
}

func TestClassifyGroupAckRespNeverGroupSend(t *testing.T) {
	// 07 §6：type=9 的群送达 ACK 响应不得消费 type=7 的等待槽——分类层就必须分开
	f := frameOfType(t, pb.MsgType_GROUP_ACK, 1, nil)
	c, err := ClassifyFrame(f)
	if err != nil {
		t.Fatal(err)
	}
	if c.Class != ClassGroupAckResp {
		t.Fatalf("type=9 响应应分类为 GroupAckResp，得到 %v", c.Class)
	}
}

func TestClassifyGroupPush(t *testing.T) {
	f := frameOfType(t, pb.MsgType_GROUP_MSG_PUSH, 1, &pb.GroupMsgPush{MsgId: 9, From: 5, GroupId: 100, Content: "g"})
	c, err := ClassifyFrame(f)
	if err != nil {
		t.Fatal(err)
	}
	if c.Class != ClassGroupPush {
		t.Fatalf("群推送应分类为 GroupPush，得到 %v", c.Class)
	}
	if c.GroupPush.GetGroupId() != 100 || c.GroupPush.GetFrom() != 5 {
		t.Fatalf("群推送字段解析不符: %+v", c.GroupPush)
	}
}

func TestClassifyGarbage(t *testing.T) {
	if _, err := ClassifyFrame([]byte("not-a-proto-frame")); err == nil {
		t.Fatal("垃圾帧应返回解码错误")
	}
}

// R01-3：wire 状态值用固定数字独立锚定（不与实现共用常量）——
// proto 契约 status：1=SERVER_RECEIVED（唯一确认态）、3=送达/未读回执；0/2/4 均不得计为确认。
func TestClassifyWireStatusValuesAnchored(t *testing.T) {
	cmid := []byte{0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19}
	const wireMsgID = uint64(987654321)

	// status=1 → 确认；status=3 → 送达回执（wire 数值字面量，防常量漂移）
	for _, tc := range []struct {
		wireStatus int32
		want       FrameClass
	}{{1, ClassC2CAckConfirm}, {3, ClassC2CDeliveryReceipt}} {
		f := frameOfType(t, pb.MsgType_C2C_ACK, 1, &pb.C2CAckReq{ClientMsgId: cmid, MsgId: wireMsgID, Status: tc.wireStatus})
		c, err := ClassifyFrame(f)
		if err != nil {
			t.Fatal(err)
		}
		if c.Class != tc.want {
			t.Fatalf("wire status=%d 应分类 %v，得到 %v", tc.wireStatus, tc.want, c.Class)
		}
		// ID 原样保留（确认匹配与回执关联依据）
		if string(c.C2CAck.GetClientMsgId()) != string(cmid) {
			t.Fatalf("clientMsgId 应原样保留: %x", c.C2CAck.GetClientMsgId())
		}
		if c.C2CAck.GetMsgId() != wireMsgID {
			t.Fatalf("msgId 应原样保留: %d", c.C2CAck.GetMsgId())
		}
	}
	// status ∈ {0,2,4}：code=1 但非 1/3 —— 不得计为确认，落 UNKNOWN 保留原值
	for _, wireStatus := range []int32{0, 2, 4} {
		f := frameOfType(t, pb.MsgType_C2C_ACK, 1, &pb.C2CAckReq{ClientMsgId: cmid, MsgId: wireMsgID, Status: wireStatus})
		c, err := ClassifyFrame(f)
		if err != nil {
			t.Fatal(err)
		}
		if c.Class == ClassC2CAckConfirm {
			t.Fatalf("wire status=%d 不得计为发送确认", wireStatus)
		}
	}
}
