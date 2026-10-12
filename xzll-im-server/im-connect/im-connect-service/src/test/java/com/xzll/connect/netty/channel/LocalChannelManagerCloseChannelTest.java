package com.xzll.connect.netty.channel;

import io.netty.channel.Channel;
import io.netty.channel.ChannelFuture;
import io.netty.channel.ChannelId;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;

import java.util.HashMap;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

/**
 * LocalChannelManager.closeChannelByUserId 单元测试（ch7 踢线通道）
 * 覆盖：本地存在活跃连接→close 并返回 true；未知/空 userId→false；不活跃连接→清理映射返回 true
 */
class LocalChannelManagerCloseChannelTest {

    private final Map<String, Channel> addedUsers = new HashMap<>();

    @AfterEach
    void tearDown() {
        addedUsers.keySet().forEach(LocalChannelManager::removeUserChannel);
        addedUsers.clear();
    }

    private Channel mockChannel(String channelIdText, boolean active) {
        Channel channel = mock(Channel.class);
        ChannelId channelId = mock(ChannelId.class);
        when(channelId.asLongText()).thenReturn(channelIdText);
        when(channel.id()).thenReturn(channelId);
        when(channel.isActive()).thenReturn(active);
        when(channel.close()).thenReturn(mock(ChannelFuture.class));
        return channel;
    }

    @Test
    void closeChannelByUserId_localActiveChannel_closesAndReturnsTrue() {
        String userId = "kick-test-1";
        Channel channel = mockChannel("kick-test-channel-1", true);
        assertTrue(LocalChannelManager.addUserChannel(userId, channel));
        addedUsers.put(userId, channel);

        boolean closed = LocalChannelManager.closeChannelByUserId(userId);

        assertTrue(closed);
        verify(channel).close();
    }

    @Test
    void closeChannelByUserId_unknownUser_returnsFalse() {
        assertFalse(LocalChannelManager.closeChannelByUserId("kick-test-nonexistent"));
    }

    @Test
    void closeChannelByUserId_nullUser_returnsFalse() {
        assertFalse(LocalChannelManager.closeChannelByUserId(null));
    }

    @Test
    void closeChannelByUserId_inactiveChannel_cleansMappingAndReturnsTrue() {
        String userId = "kick-test-2";
        Channel channel = mockChannel("kick-test-channel-2", false);
        assertTrue(LocalChannelManager.addUserChannel(userId, channel));
        addedUsers.put(userId, channel);

        boolean closed = LocalChannelManager.closeChannelByUserId(userId);

        assertTrue(closed);
        verify(channel, never()).close();
        assertNull(LocalChannelManager.getChannelByUserId(userId));
    }
}
