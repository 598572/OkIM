package com.xzll.business.service;

import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.xzll.business.entity.mysql.ImFriendRelation;
import com.xzll.business.mapper.ImFriendRelationMapper;
import com.xzll.business.mapper.ImFriendRequestMapper;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.business.service.impl.ImFriendServiceImpl;
import com.xzll.common.constant.ImConstant;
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
 * ImFriendServiceImpl.findFriendList 在线状态判定单测（走查 7 轮「通讯录在线状态看不到」）。
 *
 * 根因：路由 hash 字段是 Redisson 默认编码写入的二进制串（\x03<uid>\xb0），
 * StringCodec 读必全 miss → online 恒 false。修复后走 batchGetHash（默认编码）。
 *
 * 验收：
 * 1. 路由命中 → online=true；未命中 → false
 * 2. 路由批量查询为空 → 全部离线（不抛）
 * 3. 路由批量查询异常 → 兜底全部离线，异常不外抛
 * 4. personSign 随好友信息透传
 */
@ExtendWith(MockitoExtension.class)
class ImFriendServiceOnlineTest {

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

    private ImUserDO user(String id, String userName, String fullName, String sign) {
        ImUserDO u = new ImUserDO();
        u.setUserId(id);
        u.setUserName(userName);
        u.setUserFullName(fullName);
        u.setPersonSign(sign);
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
    void findFriendList_onlineByRouteHashHit() {
        mockFriendPage(List.of(relation("me", "f1"), relation("me", "f2")),
                List.of(user("f1", "u1", "阿伟", "签名1"), user("f2", "u2", "小明", null)));
        // 路由命中 f1，f2 不在路由表
        when(redissonUtils.batchGetHash(anyString(), anyList()))
                .thenReturn(Map.of("f1", "192.168.1.132:10001"));

        List<FriendInfoVO> result = imFriendService.findFriendList(friendListAo("me"));

        assertEquals(2, result.size());
        FriendInfoVO f1 = result.stream().filter(v -> "f1".equals(v.getFriendId())).findFirst().orElseThrow();
        FriendInfoVO f2 = result.stream().filter(v -> "f2".equals(v.getFriendId())).findFirst().orElseThrow();
        assertTrue(f1.getOnline(), "路由命中应判定在线");
        assertFalse(f2.getOnline(), "路由未命中应判定离线");
        assertEquals("签名1", f1.getPersonSign(), "签名随好友信息透传");
        assertEquals("阿伟", f1.getFriendFullName());
    }

    @Test
    void findFriendList_emptyRouteAllOffline() {
        mockFriendPage(List.of(relation("me", "f1")),
                List.of(user("f1", "u1", "阿伟", null)));
        when(redissonUtils.batchGetHash(anyString(), anyList())).thenReturn(Map.of());

        List<FriendInfoVO> result = imFriendService.findFriendList(friendListAo("me"));

        assertFalse(result.get(0).getOnline());
    }

    @Test
    void findFriendList_routeQueryExceptionFallbackOffline() {
        mockFriendPage(List.of(relation("me", "f1")),
                List.of(user("f1", "u1", "阿伟", null)));
        when(redissonUtils.batchGetHash(anyString(), anyList()))
                .thenThrow(new RuntimeException("redis down"));

        List<FriendInfoVO> result = imFriendService.findFriendList(friendListAo("me"));

        assertFalse(result.get(0).getOnline(), "redis 异常应兜底离线，不外抛");
    }

    @Test
    void findFriendList_noFriendsReturnsEmpty() {
        Page<ImFriendRelation> page = new Page<>(1, 20);
        page.setRecords(List.of());
        page.setTotal(0);
        when(friendRelationMapper.selectPage(any(), any())).thenReturn(page);

        List<FriendInfoVO> result = imFriendService.findFriendList(friendListAo("me"));

        assertTrue(result.isEmpty());
    }
}
