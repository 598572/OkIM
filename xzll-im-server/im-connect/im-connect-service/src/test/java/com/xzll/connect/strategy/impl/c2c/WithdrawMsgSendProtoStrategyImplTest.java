package com.xzll.connect.strategy.impl.c2c;

import com.xzll.common.constant.ProtoResponseCode;
import com.xzll.common.pojo.request.C2CWithdrawMsgAO;
import com.xzll.connect.cluster.provider.C2CMsgProvider;
import com.xzll.grpc.C2CWithdrawReq;
import com.xzll.grpc.ImProtoRequest;
import com.xzll.grpc.ImProtoResponse;
import com.xzll.grpc.MsgType;
import io.netty.channel.ChannelHandlerContext;
import io.netty.handler.codec.http.websocketx.BinaryWebSocketFrame;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;

/**
 * 撤回误路由兜底单测（fix-group-withdraw-redo，spec Req4「撤回失败可感知」）。
 *
 * 纯 Mockito 单测：mock Netty ctx + C2CMsgProvider，不启 Spring/不依赖 Redis。
 * 钉历史治本点——C2C 撤回策略在 msgId<=0 时回 PARAM_ERROR，不再静默 return（避免假成功）。
 */
@ExtendWith(MockitoExtension.class)
class WithdrawMsgSendProtoStrategyImplTest {

    @InjectMocks
    private WithdrawMsgSendProtoStrategyImpl strategy;

    @Mock
    private C2CMsgProvider c2CMsgProvider;

    @Mock
    private ChannelHandlerContext ctx;

    /** msgId<=0 的误路由请求 → 回 PARAM_ERROR，不静默丢弃、不执行撤回（spec 异常撤回请求被服务端拒绝）。 */
    @Test
    @DisplayName("msgId<=0 → 回 PARAM_ERROR 响应，不静默 return、不调 sendWithdrawMsg")
    void withdraw_msgIdNotPositive_returnsParamError() throws Exception {
        // given: msgId=0 的异常请求（群撤回误走 C2C 链路 / 空串转 0 等历史陷阱）
        C2CWithdrawReq req = C2CWithdrawReq.newBuilder()
                .setMsgId(0L).setFrom(1001L).setTo(1002L).build();
        ImProtoRequest protoRequest = ImProtoRequest.newBuilder()
                .setType(MsgType.C2C_WITHDRAW).setPayload(req.toByteString()).build();

        // when
        strategy.exchange(ctx, protoRequest);

        // then: 回了错误响应（不是静默 return）
        ArgumentCaptor<BinaryWebSocketFrame> cap =
                ArgumentCaptor.forClass(BinaryWebSocketFrame.class);
        verify(ctx).writeAndFlush(cap.capture());
        byte[] bytes = new byte[cap.getValue().content().readableBytes()];
        cap.getValue().content().readBytes(bytes);
        ImProtoResponse resp = ImProtoResponse.parseFrom(bytes);
        assertEquals(ProtoResponseCode.PARAM_ERROR, resp.getCode(),
                "msgId<=0 必须回 PARAM_ERROR，不得静默丢弃");

        // 且未真正执行撤回
        verifyNoInteractions(c2CMsgProvider);
    }

    /** 合法 msgId>0 → 正常执行撤回，不回错误响应（守 happy path 不被改坏）。 */
    @Test
    @DisplayName("msgId>0 → 调用 sendWithdrawMsg 执行撤回，不回错误响应")
    void withdraw_validMsgId_callsSendWithdraw() {
        // given
        C2CWithdrawReq req = C2CWithdrawReq.newBuilder()
                .setMsgId(5001L).setFrom(1001L).setTo(1002L).build();
        ImProtoRequest protoRequest = ImProtoRequest.newBuilder()
                .setType(MsgType.C2C_WITHDRAW).setPayload(req.toByteString()).build();

        // when
        strategy.exchange(ctx, protoRequest);

        // then: 执行了撤回
        verify(c2CMsgProvider).sendWithdrawMsg(any(C2CWithdrawMsgAO.class));
        // 且没有回错误响应
        verify(ctx, never()).writeAndFlush(any());
    }

    /** to<=0（接收方缺失）→ 同样回 PARAM_ERROR（spec 异常撤回请求被服务端拒绝）。 */
    @Test
    @DisplayName("to<=0 → 回 PARAM_ERROR，不执行撤回")
    void withdraw_toNotPositive_returnsParamError() {
        C2CWithdrawReq req = C2CWithdrawReq.newBuilder()
                .setMsgId(5001L).setFrom(1001L).setTo(0L).build();
        ImProtoRequest protoRequest = ImProtoRequest.newBuilder()
                .setType(MsgType.C2C_WITHDRAW).setPayload(req.toByteString()).build();

        strategy.exchange(ctx, protoRequest);

        verify(ctx).writeAndFlush(any(BinaryWebSocketFrame.class));
        verifyNoInteractions(c2CMsgProvider);
    }
}
