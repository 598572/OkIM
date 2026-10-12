package com.xzll.business.service.impl;

import com.xzll.common.utils.RedissonUtils;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.redisson.api.RedissonClient;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;

/**
 * ch08批B1(R04)：会话元数据单 Lua 原子版——去重/防护/比较逻辑在脚本内，
 * 单测钉脚本关键结构与调用参数（incrFlag），Lua 语义由联调验证。
 */
@ExtendWith(MockitoExtension.class)
class ChatListServiceImplB1Test {

    @Mock
    private RedissonUtils redissonUtils;

    @Mock
    private RedissonClient redissonClient;

    @InjectMocks
    private ChatListServiceImpl service;

    @Test
    void updateChatListMetadata_singleLua_withIncrFlag() {
        service.updateChatListMetadata("u1", "chat-abc", "100", "u2", 1000L);

        ArgumentCaptor<String> script = ArgumentCaptor.forClass(String.class);
        verify(redissonUtils, times(1)).executeLuaScriptAsStringListUseStringCodec(
            script.capture(), anyList(), any(Object[].class));
        String lua = script.getValue();
        // 关键结构钉：msgId 去重、clear_ts 防护、meta_ts 比较、条件递增
        assertTrue(lua.contains("ARGV[6]"), "脚本必须含 lastmsg 去重游标比较");
        assertTrue(lua.contains("ARGV[1]"), "脚本必须含 clear_ts 读取");
        assertTrue(lua.contains("ARGV[2]"), "脚本必须含 meta_ts 比较");
        assertTrue(lua.contains("'HGET', KEYS[1], ARGV[5]"), "脚本必须含未读读取");

        ArgumentCaptor<Object[]> args = ArgumentCaptor.forClass(Object[].class);
        verify(redissonUtils).executeLuaScriptAsStringListUseStringCodec(anyString(), anyList(), args.capture());
        Object[] a = args.getValue();
        assertEquals(9, a.length, "9 个 ARGV：5 field + meta 值 + msgId + ts + incrFlag");
        assertEquals("1", a[8], "updateChatListMetadata 递增未读");
        assertEquals("1000", a[7]);
        assertEquals("100", a[6]);
    }

    @Test
    void updateLastMessageOnly_sameLua_noIncrFlag() {
        service.updateLastMessageOnly("u1", "chat-abc", "100", "u2", 1000L);

        ArgumentCaptor<Object[]> args = ArgumentCaptor.forClass(Object[].class);
        verify(redissonUtils).executeLuaScriptAsStringListUseStringCodec(anyString(), anyList(), args.capture());
        assertEquals("0", args.getValue()[8], "updateLastMessageOnly 不递增未读");
    }

    @Test
    void legacyInlineLuaRemoved_oldThreeRttPathGone() {
        // 旧实现使用 executeLuaScriptAsLongWithStringCodec（仅未读递增）——切换后不得再出现
        service.updateChatListMetadata("u1", "chat-abc", "100", "u2", 1000L);
        verify(redissonUtils, times(0)).executeLuaScriptAsLongWithStringCodec(anyString(), anyList(), any(Object[].class));
    }
}
