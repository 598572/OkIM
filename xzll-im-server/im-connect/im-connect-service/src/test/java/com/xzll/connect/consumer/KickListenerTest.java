package com.xzll.connect.consumer;

import com.xzll.connect.netty.channel.LocalChannelManager;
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
 * KickListener.onKickEvent 单元测试（ch7 踢线通道）
 * 覆盖：本实例有该用户连接→close 并返回 true；用户不在本实例→false；非法JSON→false 不抛异常
 */
class KickListenerTest {

    private final Map<String, Channel> addedUsers = new HashMap<>();

    @AfterEach
    void tearDown() {
        addedUsers.keySet().forEach(LocalChannelManager::removeUserChannel);
        addedUsers.clear();
    }

    private Channel mockChannel(String channelIdText) {
        Channel channel = mock(Channel.class);
        ChannelId channelId = mock(ChannelId.class);
        when(channelId.asLongText()).thenReturn(channelIdText);
        when(channel.id()).thenReturn(channelId);
        when(channel.isActive()).thenReturn(true);
        when(channel.close()).thenReturn(mock(ChannelFuture.class));
        return channel;
    }

    @Test
    void onKickEvent_userHasLocalChannel_closesChannelAndReturnsTrue() {
        String userId = "kick-listener-1";
        Channel channel = mockChannel("kick-listener-channel-1");
        assertTrue(LocalChannelManager.addUserChannel(userId, channel));
        addedUsers.put(userId, channel);

        KickListener listener = new KickListener();
        String json = "{\"userId\":\"kick-listener-1\",\"deviceType\":1,\"reason\":\"logout\"}";
        boolean kicked = listener.onKickEvent(json);

        assertTrue(kicked);
        verify(channel).close();
    }

    @Test
    void onKickEvent_userNotOnThisInstance_returnsFalse() {
        KickListener listener = new KickListener();
        boolean kicked = listener.onKickEvent("{\"userId\":\"no-such-user\",\"deviceType\":1,\"reason\":\"logout\"}");

        assertFalse(kicked);
    }

    @Test
    void onKickEvent_malformedJson_returnsFalseWithoutException() {
        KickListener listener = new KickListener();
        assertFalse(listener.onKickEvent("{bad json"));
        assertFalse(listener.onKickEvent(null));
    }
}
