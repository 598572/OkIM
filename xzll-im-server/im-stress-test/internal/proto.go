package internal

import (
	"crypto/rand"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"time"

	pb "im-stress-test/internal/proto"

	"google.golang.org/protobuf/proto"
)

// UUID 转 16 字节（和 Java ProtoConverterUtil.uuidStringToBytes 一致：MSB + LSB 大端序）
func UUIDToBytes(msb, lsb uint64) []byte {
	buf := make([]byte, 16)
	binary.BigEndian.PutUint64(buf[0:8], msb)
	binary.BigEndian.PutUint64(buf[8:16], lsb)
	return buf
}

// NewClientMsgId 生成 16 字节随机 clientMsgId（crypto/rand，跨调用不重复）。
// 返回 (字节, hex key)。16 字节与协议契约一致（UUID 16B）。
func NewClientMsgId() ([]byte, string) {
	b := make([]byte, 16)
	if _, err := rand.Read(b); err != nil {
		// crypto/rand 失败极罕见；退化用纳秒时间戳保证唯一性
		now := uint64(time.Now().UnixNano())
		binary.BigEndian.PutUint64(b[0:8], now)
		binary.BigEndian.PutUint64(b[8:16], now^0x9e3779b97f4a7c15)
	}
	return b, hex.EncodeToString(b)
}

// BuildC2CSendFrame 构建 C2C 消息请求的二进制帧；返回 (帧, clientMsgId 字节, hex key)。
// clientMsgId 由调用方持有用于匹配服务端 ACK。
func BuildC2CSendFrame(from, to int64, content string) ([]byte, []byte, string, error) {
	clientMsgId, key := NewClientMsgId()

	c2c := &pb.C2CSendReq{
		ClientMsgId: clientMsgId,
		MsgId:       0, // 服务端补雪花
		From:        uint64(from),
		To:          uint64(to),
		Format:      1, // 文本消息
		Content:     content,
		Time:        uint64(time.Now().UnixMilli()),
	}

	payload, err := proto.Marshal(c2c)
	if err != nil {
		return nil, nil, "", fmt.Errorf("marshal C2CSendReq: %w", err)
	}

	req := &pb.ImProtoRequest{
		Type:    pb.MsgType_C2C_SEND,
		Payload: payload,
	}
	frame, err := proto.Marshal(req)
	if err != nil {
		return nil, nil, "", fmt.Errorf("marshal ImProtoRequest: %w", err)
	}
	return frame, clientMsgId, key, nil
}

// 服务端 ACK 场景的 C2CAckReq.status（proto 契约：1=SERVER_RECEIVED；3=送达/未读）
const (
	AckStatusServerReceived = 1
	AckStatusDelivered      = 3
)

// BuildC2CAckFrame 构建客户端 ACK 上行帧（接收方收到推送后回复）。
// 契约（SDK _sendSmartAck 同源）：from/to 与推送对调——from=自己(推送的 to)，to=原发送方(推送的 from)，status=3。
func BuildC2CAckFrame(clientMsgId []byte, msgId, from, to uint64) ([]byte, error) {
	ack := &pb.C2CAckReq{
		ClientMsgId: clientMsgId,
		MsgId:       msgId,
		From:        from,
		To:          to,
		Status:      AckStatusDelivered,
	}
	payload, err := proto.Marshal(ack)
	if err != nil {
		return nil, fmt.Errorf("marshal C2CAckReq: %w", err)
	}
	req := &pb.ImProtoRequest{
		Type:    pb.MsgType_C2C_ACK,
		Payload: payload,
	}
	return proto.Marshal(req)
}

// BuildGroupAckFrame 构建群送达 ACK 上行帧（type=9）：逐条、status=3（09 §2，无批量协议）。
func BuildGroupAckFrame(msgID, userID, groupID uint64, status int32) ([]byte, error) {
	ack := &pb.GroupAckReq{
		MsgId:   msgID,
		UserId:  userID,
		GroupId: groupID,
		Status:  status,
	}
	payload, err := proto.Marshal(ack)
	if err != nil {
		return nil, fmt.Errorf("marshal GroupAckReq: %w", err)
	}
	req := &pb.ImProtoRequest{
		Type:    pb.MsgType_GROUP_ACK,
		Payload: payload,
	}
	return proto.Marshal(req)
}

// 构建 Group 消息请求的二进制帧
func BuildGroupFrame(from, groupID int64, content string) ([]byte, error) {
	return BuildGroupFrameAt(from, groupID, content, nil)
}

// BuildGroupFrameAt 构建可携带 @ 用户列表的群消息帧（CH12 造数用；atUserIDs 为空等价 BuildGroupFrame）。
func BuildGroupFrameAt(from, groupID int64, content string, atUserIDs []uint64) ([]byte, error) {
	group := &pb.GroupSendReq{
		MsgId:     0,
		From:      uint64(from),
		GroupId:   uint64(groupID),
		Format:    1,
		Content:   content,
		Time:      uint64(time.Now().UnixMilli()),
		AtUserIds: atUserIDs,
	}

	payload, err := proto.Marshal(group)
	if err != nil {
		return nil, fmt.Errorf("marshal GroupSendReq: %w", err)
	}

	req := &pb.ImProtoRequest{
		Type:    pb.MsgType_GROUP_SEND,
		Payload: payload,
	}

	return proto.Marshal(req)
}

// ChatType C2C 与群聊的已读回执 chatType 取值（对齐 Java ReadReceiptProtoStrategyImpl）。
const (
	ChatTypeC2C   int32 = 1
	ChatTypeGroup int32 = 2
)

// 解析服务端响应
func ParseResponse(data []byte) (*pb.ImProtoResponse, error) {
	resp := &pb.ImProtoResponse{}
	if err := proto.Unmarshal(data, resp); err != nil {
		return nil, fmt.Errorf("unmarshal ImProtoResponse: %w", err)
	}
	return resp, nil
}

// BuildReadReceiptFrame 构建已读回执帧（type=14，C2C/群共用，T1）。
// to：C2C=对端 uid；群=groupId。chatId 传 0——服务端按 from/to/chatType 自行重建
//（ReadReceiptProtoStrategyImpl exchange 内 buildC2CChatId/buildGroupChatId）。
func BuildReadReceiptFrame(from, to, lastReadMsgID int64, chatType int32) ([]byte, error) {
	req := &pb.ReadReceiptReq{
		ChatId:        0, // 服务端重建，客户端不猜
		FromUserId:    uint64(from),
		ToUserId:      uint64(to),
		LastReadMsgId: uint64(lastReadMsgID),
		ChatType:      chatType,
	}
	payload, err := proto.Marshal(req)
	if err != nil {
		return nil, fmt.Errorf("marshal ReadReceiptReq: %w", err)
	}
	return proto.Marshal(&pb.ImProtoRequest{Type: pb.MsgType_READ_RECEIPT, Payload: payload})
}

// ParseReadReceiptPush 从 READ_RECEIPT_PUSH 响应 payload 解析 ReadReceiptPush。
func ParseReadReceiptPush(resp *pb.ImProtoResponse) (*pb.ReadReceiptPush, error) {
	push := &pb.ReadReceiptPush{}
	if err := proto.Unmarshal(resp.GetPayload(), push); err != nil {
		return nil, fmt.Errorf("unmarshal ReadReceiptPush: %w", err)
	}
	return push, nil
}

// ParseC2CAck 从 C2C_ACK 响应 payload 解析 C2CAckReq。
func ParseC2CAck(resp *pb.ImProtoResponse) (*pb.C2CAckReq, error) {
	ack := &pb.C2CAckReq{}
	if err := proto.Unmarshal(resp.GetPayload(), ack); err != nil {
		return nil, fmt.Errorf("unmarshal C2CAckReq: %w", err)
	}
	return ack, nil
}

// ParseC2CPush 从 C2C_MSG_PUSH 响应 payload 解析 C2CMsgPush。
func ParseC2CPush(resp *pb.ImProtoResponse) (*pb.C2CMsgPush, error) {
	push := &pb.C2CMsgPush{}
	if err := proto.Unmarshal(resp.GetPayload(), push); err != nil {
		return nil, fmt.Errorf("unmarshal C2CMsgPush: %w", err)
	}
	return push, nil
}
