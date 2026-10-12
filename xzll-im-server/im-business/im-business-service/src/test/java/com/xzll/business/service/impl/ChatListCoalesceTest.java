package com.xzll.business.service.impl;

import com.xzll.business.service.ChatMetaUpdate;
import org.junit.jupiter.api.Test;

import java.util.Arrays;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * v20 chat-meta 合并刷写：纯合并函数的语义单测。
 * 背景：10K/s 下 Redis 单实例被 Lua 调用数打满（每消息 收+发 2 次 chat-meta Lua），
 * 合并后按 (userId,chatId) 每窗口 1 次 Lua，未读按窗口增量 delta 递增。
 */
class ChatListCoalesceTest {

    private ChatMetaUpdate u(String user, String chat, String msgId, long ts, boolean incr) {
        return new ChatMetaUpdate(user, chat, msgId, "from-" + user, ts, incr);
    }

    @Test
    void 同窗口同会话合并为最新一条且未读按去重消息数递增() {
        List<ChatMetaUpdate> in = Arrays.asList(
                u("b1", "c1", "m1", 1000, true),
                u("b1", "c1", "m2", 2000, true),
                u("b1", "c1", "m3", 3000, true));
        ChatListServiceImpl.CoalescedMeta out = ChatListServiceImpl.coalesce(in).get("b1\u0001c1");
        assertEquals("m3", out.msgId());
        assertEquals(3000, out.timestamp());
        assertEquals(3, out.unreadDelta());
    }

    @Test
    void 不同用户或不同会话各自独立合并() {
        List<ChatMetaUpdate> in = Arrays.asList(
                u("b1", "c1", "m1", 1000, true),
                u("b2", "c1", "m2", 2000, true),
                u("b1", "c2", "m3", 3000, true));
        var merged = ChatListServiceImpl.coalesce(in);
        assertEquals(3, merged.size());
        assertEquals(1, merged.get("b1\u0001c1").unreadDelta());
        assertEquals(1, merged.get("b2\u0001c1").unreadDelta());
        assertEquals(1, merged.get("b1\u0001c2").unreadDelta());
    }

    @Test
    void 不递增未读的更新不影响增量() {
        List<ChatMetaUpdate> in = Arrays.asList(
                u("b1", "c1", "m1", 1000, false),
                u("b1", "c1", "m2", 2000, true),
                u("b1", "c1", "m3", 3000, false));
        ChatListServiceImpl.CoalescedMeta out = ChatListServiceImpl.coalesce(in).get("b1\u0001c1");
        assertEquals("m3", out.msgId());
        assertEquals(1, out.unreadDelta());
    }

    @Test
    void 窗口内重复msgId只计一次未读() {
        List<ChatMetaUpdate> in = Arrays.asList(
                u("b1", "c1", "m1", 1000, true),
                u("b1", "c1", "m1", 1001, true),
                u("b1", "c1", "m2", 2000, true));
        ChatListServiceImpl.CoalescedMeta out = ChatListServiceImpl.coalesce(in).get("b1\u0001c1");
        assertEquals("m2", out.msgId());
        assertEquals(2, out.unreadDelta());
    }

    @Test
    void 时间戳乱序时仍取最新摘要() {
        List<ChatMetaUpdate> in = Arrays.asList(
                u("b1", "c1", "m9", 9000, true),
                u("b1", "c1", "m1", 1000, true));
        ChatListServiceImpl.CoalescedMeta out = ChatListServiceImpl.coalesce(in).get("b1\u0001c1");
        assertEquals("m9", out.msgId());
        assertEquals(9000, out.timestamp());
        assertEquals(2, out.unreadDelta());
    }

    @Test
    void 全部不递增时增量为零但仍更新摘要() {
        List<ChatMetaUpdate> in = Arrays.asList(
                u("b1", "c1", "m1", 1000, false),
                u("b1", "c1", "m2", 2000, false));
        ChatListServiceImpl.CoalescedMeta out = ChatListServiceImpl.coalesce(in).get("b1\u0001c1");
        assertTrue(out.unreadDelta() == 0);
        assertEquals("m2", out.msgId());
    }
}
