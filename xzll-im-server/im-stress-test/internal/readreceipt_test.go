package internal

import (
	"bytes"
	"testing"
	"time"

	pb "im-stress-test/internal/proto"

	"google.golang.org/protobuf/proto"
)

// T1：已读回执帧构造 → 分类能识别 type=15 推送。
func TestBuildReadReceiptFrameRoundtrip(t *testing.T) {
	frame, err := BuildReadReceiptFrame(151394708483, 2099982676900581376, 2099991234567890, ChatTypeGroup)
	if err != nil {
		t.Fatalf("构建已读回执帧失败: %v", err)
	}
	resp := &pb.ImProtoResponse{}
	if err := proto.Unmarshal(frame, resp); err != nil {
		t.Fatalf("帧不是合法 ImProtoResponse: %v", err)
	}
	if resp.GetType() != pb.MsgType_READ_RECEIPT {
		t.Fatalf("type=%v，应为 READ_RECEIPT(14)", resp.GetType())
	}
	req := &pb.ReadReceiptReq{}
	if err := proto.Unmarshal(resp.GetPayload(), req); err != nil {
		t.Fatalf("payload 不是合法 ReadReceiptReq: %v", err)
	}
	if req.GetFromUserId() != 151394708483 || req.GetToUserId() != 2099982676900581376 {
		t.Fatalf("from/to 不符: %d/%d", req.GetFromUserId(), req.GetToUserId())
	}
	if req.GetLastReadMsgId() != 2099991234567890 {
		t.Fatalf("lastReadMsgId 不符: %d", req.GetLastReadMsgId())
	}
	if req.GetChatType() != ChatTypeGroup {
		t.Fatalf("chatType 应为 2(群)，得到 %d", req.GetChatType())
	}
	if req.GetChatId() != 0 {
		t.Fatalf("chatId 应传 0（服务端重建）: %d", req.GetChatId())
	}
}

// T1：type=15 推送分类 + 字段透传。
func TestClassifyReadReceiptPush(t *testing.T) {
	push := &pb.ReadReceiptPush{
		ChatId: 0, FromUserId: 111, ToUserId: 222,
		LastReadMsgId: 999, ChatType: ChatTypeGroup,
	}
	payload, err := proto.Marshal(push)
	if err != nil {
		t.Fatal(err)
	}
	frame, err := proto.Marshal(&pb.ImProtoResponse{
		Type: pb.MsgType_READ_RECEIPT_PUSH, Code: 1, Payload: payload,
	})
	if err != nil {
		t.Fatal(err)
	}
	cls, err := ClassifyFrame(frame)
	if err != nil {
		t.Fatal(err)
	}
	if cls.Class != ClassReadReceiptPush {
		t.Fatalf("分类=%v，应为 ClassReadReceiptPush", cls.Class)
	}
	if cls.Rrcp.GetFromUserId() != 111 || cls.Rrcp.GetToUserId() != 222 || cls.Rrcp.GetLastReadMsgId() != 999 {
		t.Fatalf("字段透传不符: %+v", cls.Rrcp)
	}
}

// newTestClientWithReadPolicy 最小可测 WSClient（不拨号；outbox 可排空校验帧）。
func newTestClientWithReadPolicy(t *testing.T, ratio, throttleN int, throttle time.Duration) *WSClient {
	t.Helper()
	c := &WSClient{userID: 100, outbox: make(chan outFrame, 16), done: make(chan struct{})}
	c.SetReadPolicy(ratio, throttleN, throttle)
	if !c.readEnabled {
		t.Fatalf("SetReadPolicy(%d) 后 readEnabled 应为 true", ratio)
	}
	return c
}

// T1：确定性比例选择——ratio=100 全标记，ratio=0/关闭全不标记。
func TestMaybeMarkReadRatio(t *testing.T) {
	c := newTestClientWithReadPolicy(t, 100, 5, time.Hour)
	for i := 0; i < 50; i++ {
		c.maybeMarkRead("g:1", ChatTypeGroup, 1, uint64(i+1))
	}
	if got := len(c.readBufs); got != 1 {
		t.Fatalf("应只有 1 个会话缓冲，得到 %d", got)
	}
	buf := c.readBufs["g:1"]
	if buf.lastMsgID != 50 {
		t.Fatalf("水位线应为 50（只升不降），得到 %d", buf.lastMsgID)
	}

	off := &WSClient{userID: 100, outbox: make(chan outFrame, 16), done: make(chan struct{})}
	off.SetReadPolicy(0, 5, time.Hour)
	if off.readEnabled {
		t.Fatal("ratio=0 应保持关闭")
	}
	off.maybeMarkRead("g:1", ChatTypeGroup, 1, 7)
	if len(off.readBufs) != 0 {
		t.Fatal("关闭态不应产生缓冲")
	}
}

// T1：节流策略——满 throttleN 条冲刷（outbox 出现 type=14 帧），尾部由 flushAllReadReceipts 兜底。
func TestMaybeMarkReadThrottleFlush(t *testing.T) {
	c := newTestClientWithReadPolicy(t, 100, 3, time.Hour)
	flushed := 0
	for i := 1; i <= 7; i++ {
		if c.maybeMarkRead("g:9", ChatTypeGroup, 9, uint64(i)) {
			flushed++
		}
		select { // 排空 outbox 并验证帧类型
		case f := <-c.outbox:
			if f.kind != ofReadReceipt {
				t.Fatalf("冲刷帧 kind=%q，应为 ofReadReceipt", f.kind)
			}
			resp, err := ParseResponse(f.data)
			if err != nil || resp.GetType() != pb.MsgType_READ_RECEIPT {
				t.Fatalf("冲刷帧不是 type=14: %v", err)
			}
		default:
		}
		_ = flushed
	}
	// 7 条 / 批 3 → 冲刷 2 次，尾部 1 条未满批
	if c.readBufs["g:9"].count != 1 {
		t.Fatalf("尾部应剩 1 条未冲刷，得到 %d", c.readBufs["g:9"].count)
	}
	// 兜底冲刷（模拟心跳 tick）：节流窗未到期不冲刷；回拨 lastSent 越窗后必冲刷
	c.flushAllReadReceipts()
	if c.readBufs["g:9"].count != 1 {
		t.Fatalf("节流窗未到期不应冲刷，得到 %d", c.readBufs["g:9"].count)
	}
	c.readBufs["g:9"].lastSent = time.Now().Add(-2 * c.readThrottle)
	c.flushAllReadReceipts()
	if c.readBufs["g:9"].count != 0 {
		t.Fatalf("flushAllReadReceipts 越窗后应清空，得到 %d", c.readBufs["g:9"].count)
	}
	// 冲刷帧的水位线=第 7 条
	if buf := c.readBufs["g:9"]; buf.lastMsgID != 7 {
		t.Fatalf("水位线应保持 7，得到 %d", buf.lastMsgID)
	}
	_ = bytes.MinRead
}
