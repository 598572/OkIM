package com.xzll.business.service;

import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.xzll.business.entity.mysql.ImFriendRelation;
import com.xzll.business.mapper.ImFriendRelationMapper;
import com.xzll.business.mapper.ImFriendRequestMapper;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.business.service.impl.ImFriendServiceImpl;
import com.xzll.common.pojo.entity.ImUserDO;
import com.xzll.common.pojo.request.FriendListAO;
import com.xzll.common.pojo.response.FriendInfoVO;
import com.xzll.common.utils.RedissonUtils;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.when;

/**
 * findFriendList 展示优先级单测（user-status-sync 1.6/2.1）。
 *
 * 服务端定调语义：
 * - VO.userStatus = 最终展示值（0-5），online = 真实连接状态（语义不变）
 * - 优先级：手动状态显式非默认（≠0）且连接在线 → 手动状态；
 *           默认（0/null）→ 按连接判定（连接在线=0 在线，连接离线=5 离线）；
 *           连接离线 → 一律 5 离线（连接断了不能显示「在线/忙碌/学习中」类状态）
 */
@ExtendWith(MockitoExtension.class)
class ImFriendServiceUserStatusTest {

    @Mock
    private ImFriendRequestMapper friendRequestMapper;

    @Mock
    private ImFriendRelationMapper friendRelationMapper;

    @Mock
    private ImUserMapper userMapper;

    @Mock
    private FriendRequestPushService friendRequestPushService;

    @Mock
    private com.xzll.common.util.msgId.SnowflakeIdService snowflakeIdService;

    @Mock
    private ImC2CMsgRecordService imC2CMsgRecordService;

    @Mock
    private ImChatService imChatService;

    @Mock
    private ChatListService chatListService;

    @Mock
    private RedissonUtils redissonUtils;

    @InjectMocks
    private ImFriendServiceImpl imFriendService;

    @BeforeEach
    void setUp() {
        ReflectionTestUtils.setField(imFriendService, "fileBaseUrl",
                "http://localhost:8080/im-business/api/file/");
    }

    private ImFriendRelation relation(String userId, String friendId) {
        ImFriendRelation r = new ImFriendRelation();
        r.setUserId(userId);
        r.setFriendId(friendId);
        r.setDelFlag(false);
        return r;
    }

    private ImUserDO user(String id, Integer userStatus) {
        ImUserDO u = new ImUserDO();
        u.setUserId(id);
        u.setUserStatus(userStatus);
        return u;
    }

    private void mockFriendPage(List<ImFriendRelation> relations, List<ImUserDO> users) {
        Page<ImFriendRelation> page = new Page<>(1, 20);
        page.setRecords(relations);
        page.setTotal(relations.size());
        when(friendRelationMapper.selectPage(any(), any())).thenReturn(page);
        when(userMapper.selectList(any())).thenReturn(users);
    }

    private FriendListAO friendListAo(String userId) {
        FriendListAO ao = new FriendListAO();
        ao.setUserId(userId);
        return ao;
    }

    @Test
    void findFriendList_manualOffline_overridesConnectedOnline() {
        // 手动离线(5) + 连接在线 → 展示 5 离线（手动离线=真离线）
        mockFriendPage(List.of(relation("me", "f1")), List.of(user("f1", 5)));
        when(redissonUtils.batchGetHash(anyString(), anyList()))
                .thenReturn(Map.of("f1", "192.168.1.132:10001"));

        List<FriendInfoVO> result = imFriendService.findFriendList(friendListAo("me"));

        assertEquals(5, result.get(0).getUserStatus(), "手动离线应覆盖连接在线");
        assertTrue(result.get(0).getOnline(), "online 仍表示真实连接状态");
    }

    @Test
    void findFriendList_defaultStatus_connectedShowsOnline() {
        // 默认(0) + 连接在线 → 展示 0 在线
        mockFriendPage(List.of(relation("me", "f1")), List.of(user("f1", 0)));
        when(redissonUtils.batchGetHash(anyString(), anyList()))
                .thenReturn(Map.of("f1", "192.168.1.132:10001"));

        List<FriendInfoVO> result = imFriendService.findFriendList(friendListAo("me"));

        assertEquals(0, result.get(0).getUserStatus(), "默认状态+连接在线应展示在线");
    }

    @Test
    void findFriendList_defaultStatus_disconnectedShowsOffline() {
        // 默认(0) + 连接离线 → 展示 5 离线
        mockFriendPage(List.of(relation("me", "f1")), List.of(user("f1", 0)));
        when(redissonUtils.batchGetHash(anyString(), anyList())).thenReturn(Map.of());

        List<FriendInfoVO> result = imFriendService.findFriendList(friendListAo("me"));

        assertEquals(5, result.get(0).getUserStatus(), "默认状态+连接离线应展示离线");
        assertFalse(result.get(0).getOnline());
    }

    @Test
    void findFriendList_learning_connectedShowsLearning() {
        // 学习中(4) + 连接在线 → 展示 4 学习中
        mockFriendPage(List.of(relation("me", "f1")), List.of(user("f1", 4)));
        when(redissonUtils.batchGetHash(anyString(), anyList()))
                .thenReturn(Map.of("f1", "192.168.1.132:10001"));

        List<FriendInfoVO> result = imFriendService.findFriendList(friendListAo("me"));

        assertEquals(4, result.get(0).getUserStatus(), "手动学习中应透出");
    }

    @Test
    void findFriendList_learning_disconnectedFallsBackOffline() {
        // 学习中(4) + 连接离线 → 展示 5 离线（连接断了不能显示在线类状态）
        mockFriendPage(List.of(relation("me", "f1")), List.of(user("f1", 4)));
        when(redissonUtils.batchGetHash(anyString(), anyList())).thenReturn(Map.of());

        List<FriendInfoVO> result = imFriendService.findFriendList(friendListAo("me"));

        assertEquals(5, result.get(0).getUserStatus(), "连接离线应兜底离线");
    }

    @Test
    void findFriendList_nullStatus_disconnectedShowsOffline() {
        // 老数据 userStatus 为 null（防御）→ 按默认 0 处理，连接离线 → 5
        mockFriendPage(List.of(relation("me", "f1")), List.of(user("f1", null)));
        when(redissonUtils.batchGetHash(anyString(), anyList())).thenReturn(Map.of());

        List<FriendInfoVO> result = imFriendService.findFriendList(friendListAo("me"));

        assertEquals(5, result.get(0).getUserStatus(), "null 状态按默认处理，连接离线应展示离线");
    }
}
