package com.xzll.business.service;

import com.baomidou.mybatisplus.core.MybatisConfiguration;
import com.baomidou.mybatisplus.core.metadata.TableInfoHelper;
import com.xzll.business.entity.mysql.ImFriendRelation;
import com.xzll.business.mapper.ImFriendRelationMapper;
import com.xzll.business.mapper.ImFriendRequestMapper;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.business.service.impl.ImFriendServiceImpl;
import com.xzll.common.pojo.request.FriendRequestSendAO;
import org.apache.ibatis.builder.MapperBuilderAssistant;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * sendFriendRequest 友好返回单测（ch7 微信级走查修复2）：
 * 已是好友 / 已有待处理申请 时抛出的 IllegalArgumentException 携带可直接透出的友好文案。
 */
@ExtendWith(MockitoExtension.class)
class ImFriendServiceSendRequestTest {

    @Mock
    private ImFriendRequestMapper friendRequestMapper;

    @Mock
    private ImFriendRelationMapper friendRelationMapper;

    @Mock
    private ImUserMapper userMapper;

    @Mock
    private FriendRequestPushService friendRequestPushService;

    @InjectMocks
    private ImFriendServiceImpl imFriendService;

    @BeforeAll
    static void initMybatisPlusTableInfo() {
        // 无 Spring 上下文下初始化实体元数据，供 LambdaQueryWrapper 解析列名
        TableInfoHelper.initTableInfo(new MapperBuilderAssistant(new MybatisConfiguration(), ""), ImFriendRelation.class);
        TableInfoHelper.initTableInfo(new MapperBuilderAssistant(new MybatisConfiguration(), ""), com.xzll.business.entity.mysql.ImFriendRequest.class);
    }

    private FriendRequestSendAO ao(String from, String to) {
        FriendRequestSendAO a = new FriendRequestSendAO();
        a.setFromUserId(from);
        a.setToUserId(to);
        a.setRequestMessage("加个好友吧");
        return a;
    }

    @Test
    void sendFriendRequest_alreadyFriend_throwsFriendlyMessage() {
        when(friendRelationMapper.selectCount(any())).thenReturn(1L);

        IllegalArgumentException ex = assertThrows(IllegalArgumentException.class,
                () -> imFriendService.sendFriendRequest(ao("1001", "1002")));

        assertEquals("你们已经是好友了", ex.getMessage());
        verify(friendRequestMapper, never()).insert(any());
    }

    @Test
    void sendFriendRequest_pendingRequestExists_throwsFriendlyMessage() {
        when(friendRelationMapper.selectCount(any())).thenReturn(0L);
        when(friendRequestMapper.selectOne(any())).thenReturn(new com.xzll.business.entity.mysql.ImFriendRequest());

        IllegalArgumentException ex = assertThrows(IllegalArgumentException.class,
                () -> imFriendService.sendFriendRequest(ao("1001", "1002")));

        assertEquals("已发送过好友申请，请等待对方处理", ex.getMessage());
        verify(friendRequestMapper, never()).insert(any());
    }

    @Test
    void sendFriendRequest_selfRequest_throws() {
        IllegalArgumentException ex = assertThrows(IllegalArgumentException.class,
                () -> imFriendService.sendFriendRequest(ao("1001", "1001")));

        assertTrue(ex.getMessage().contains("自己"));
        verify(friendRequestMapper, never()).insert(any());
    }

    @Test
    void sendFriendRequest_normalPath_insertsPendingRequest() {
        when(friendRelationMapper.selectCount(any())).thenReturn(0L);
        when(friendRequestMapper.selectOne(any())).thenReturn(null);
        when(friendRequestMapper.insert(any())).thenReturn(1);
        when(userMapper.selectOne(any())).thenReturn(null); // 推送前查用户，查不到不影响主流程

        String requestId = imFriendService.sendFriendRequest(ao("1001", "1002"));

        assertNotNull(requestId);
        verify(friendRequestMapper).insert(any());
    }
}
