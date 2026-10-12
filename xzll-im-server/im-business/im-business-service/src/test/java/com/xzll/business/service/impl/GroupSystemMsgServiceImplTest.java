package com.xzll.business.service.impl;

import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.request.GroupSendMsgAO;
import com.xzll.common.util.ChatIdUtils;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;

/**
 * feat-group-permissions 2.2：群系统消息 AO 构造契约。
 *
 * 钉死 msgFormat=9（系统消息）、content、chatId、fromUserId 等，供禁言/全员禁言/转让广播复用。
 * 客户端按 msgFormat=9 识别系统消息并刷新权限态。
 */
class GroupSystemMsgServiceImplTest {

    @Test
    void buildSystemMsg_setsSystemFormatAndFields() {
        GroupSystemMsgServiceImpl service = new GroupSystemMsgServiceImpl();

        GroupSendMsgAO ao = service.buildSystemMsg("1", "M 已被管理员禁言", "9001", 123456L);

        assertEquals(Integer.valueOf(9), ao.getMsgFormat(), "系统消息 msgFormat 必须为 9");
        assertEquals("M 已被管理员禁言", ao.getMsgContent());
        assertEquals("1", ao.getGroupId());
        assertEquals("9001", ao.getMsgId());
        assertEquals("9001", ao.getClientMsgId());
        assertEquals(123456L, ao.getMsgCreateTime());
        assertEquals(
            ChatIdUtils.buildGroupChatId(ImConstant.DEFAULT_BIZ_TYPE, 1L),
            ao.getChatId());
        assertEquals("0", ao.getFromUserId(), "系统消息发送者为 0");
    }
}
