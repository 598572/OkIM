package com.xzll.connect.strategy.impl.group;

import com.xzll.common.constant.ProtoResponseCode;
import com.xzll.grpc.ImProtoResponse;
import com.xzll.grpc.MsgType;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;

/**
 * feat-group-permissions 2.1：群发消息错误响应必须同时下发 code + msg(field4)。
 *
 * 现状 bug：sendErrorResponse 收了 errorMsg 却硬编码 PARAM_ERROR、从不 setMsg，
 * 客户端无法区分"不在群"与"被禁言"。本测试钉死 buildErrorResponse 的 code/msg 下发，
 * 为批次3禁言拒绝填 MUTED 码铺路。
 */
class GroupMsgSendProtoStrategyErrorResponseTest {

    @Test
    void buildErrorResponse_setsMutedCodeAndMsg() {
        GroupMsgSendProtoStrategyImpl strategy = new GroupMsgSendProtoStrategyImpl();

        ImProtoResponse resp = strategy.buildErrorResponse(ProtoResponseCode.MUTED, "您已被禁言");

        assertEquals(ProtoResponseCode.MUTED, resp.getCode());
        assertEquals("您已被禁言", resp.getMsg());
        assertEquals(MsgType.GROUP_SEND, resp.getType());
    }

    @Test
    void buildErrorResponse_setsParamErrorAndMsg() {
        GroupMsgSendProtoStrategyImpl strategy = new GroupMsgSendProtoStrategyImpl();

        ImProtoResponse resp = strategy.buildErrorResponse(ProtoResponseCode.PARAM_ERROR, "您不在该群中");

        assertEquals(ProtoResponseCode.PARAM_ERROR, resp.getCode());
        assertEquals("您不在该群中", resp.getMsg());
    }
}
