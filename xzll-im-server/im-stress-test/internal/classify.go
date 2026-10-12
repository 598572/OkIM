package internal

import (
	pb "im-stress-test/internal/proto"

	"google.golang.org/protobuf/proto"
)

// FrameClass 协议帧分类（07 §6 / 09 §1/§3 的判定规则固化于此，纯函数可单测）。
// 发送确认判定只认分类结果，调用方不得各自解释原始帧。
type FrameClass int

const (
	ClassUnknown FrameClass = iota
	ClassC2CAckConfirm      // C2C_ACK code=1 status=1 —— 唯一计入发送确认的类别
	ClassC2CDeliveryReceipt // C2C_ACK code=1 status=3 —— 对方送达回执，另计不混入确认
	ClassC2CAckUnknown      // C2C_ACK code!=1 —— 受理 UNKNOWN（保留 code）
	ClassC2CPush            // C2C_MSG_PUSH code=1 —— 合法推送，须回送达 ACK
	ClassPushIllegal        // C2C_MSG_PUSH / GROUP_MSG_PUSH code!=1 —— 非法推送，不回 ACK 只观测
	ClassGroupSendOK        // type=7 code=1 空 payload —— 群发送成功
	ClassGroupSendReject    // type=7 code=-1/-5 —— 入 MQ 前明确拒绝
	ClassGroupSendUnknown   // type=7 其他 code —— 受理 UNKNOWN
	ClassGroupAckResp       // type=9 响应 —— 群送达 ACK 的服务端回执，绝不消费 type=7 等待
	ClassGroupPush          // GROUP_MSG_PUSH code=1 —— 群推送（含发送者回显），须回 type=9 ACK
	ClassReadReceiptPush    // READ_RECEIPT_PUSH code=1 —— 已读回执推送（type=15，T1）
	ClassOther              // 其余类型（透传给上层观测）
)

// Classified 一帧的分类产物；按类别只填对应 payload 字段。
type Classified struct {
	Class     FrameClass
	Code      int32
	Msg       string
	RawType   pb.MsgType
	C2CAck    *pb.C2CAckReq
	C2CPush   *pb.C2CMsgPush
	GroupPush *pb.GroupMsgPush
	Rrcp      *pb.ReadReceiptPush
}

// ClassifyFrame 解码并分类一个服务端下行帧（ImProtoResponse）。
// 解码失败返回错误（由调用方计协议异常）；分类本身不做任何计数。
func ClassifyFrame(data []byte) (*Classified, error) {
	resp := &pb.ImProtoResponse{}
	if err := proto.Unmarshal(data, resp); err != nil {
		return nil, err
	}
	c := &Classified{Code: resp.GetCode(), Msg: resp.GetMsg(), RawType: resp.GetType()}
	switch resp.GetType() {
	case pb.MsgType_C2C_ACK:
		ack := &pb.C2CAckReq{}
		if err := proto.Unmarshal(resp.GetPayload(), ack); err != nil {
			return nil, err
		}
		c.C2CAck = ack
		switch {
		case resp.GetCode() != 1:
			c.Class = ClassC2CAckUnknown
		case ack.GetStatus() == AckStatusServerReceived:
			c.Class = ClassC2CAckConfirm
		case ack.GetStatus() == AckStatusDelivered:
			c.Class = ClassC2CDeliveryReceipt
		default:
			// code=1 但 status 既非 1 也非 3：按受理 UNKNOWN 保留原值，不猜语义
			c.Class = ClassC2CAckUnknown
		}
	case pb.MsgType_C2C_MSG_PUSH:
		push := &pb.C2CMsgPush{}
		if err := proto.Unmarshal(resp.GetPayload(), push); err != nil {
			return nil, err
		}
		c.C2CPush = push
		if resp.GetCode() == 1 {
			c.Class = ClassC2CPush
		} else {
			c.Class = ClassPushIllegal
		}
	case pb.MsgType_GROUP_SEND:
		// 09 §3：成功/错误响应均 type=7；payload 空不解析
		switch resp.GetCode() {
		case 1:
			c.Class = ClassGroupSendOK
		case -1, -5:
			c.Class = ClassGroupSendReject
		default:
			c.Class = ClassGroupSendUnknown
		}
	case pb.MsgType_GROUP_ACK:
		c.Class = ClassGroupAckResp
	case pb.MsgType_GROUP_MSG_PUSH:
		push := &pb.GroupMsgPush{}
		if err := proto.Unmarshal(resp.GetPayload(), push); err != nil {
			return nil, err
		}
		c.GroupPush = push
		if resp.GetCode() == 1 {
			c.Class = ClassGroupPush
		} else {
			c.Class = ClassPushIllegal
		}
	case pb.MsgType_READ_RECEIPT_PUSH:
		rrcp := &pb.ReadReceiptPush{}
		if err := proto.Unmarshal(resp.GetPayload(), rrcp); err != nil {
			return nil, err
		}
		c.Rrcp = rrcp
		if resp.GetCode() == 1 {
			c.Class = ClassReadReceiptPush
		} else {
			c.Class = ClassOther
		}
	default:
		c.Class = ClassOther
	}
	return c, nil
}
