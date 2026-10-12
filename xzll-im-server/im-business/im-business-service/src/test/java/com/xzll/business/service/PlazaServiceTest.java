package com.xzll.business.service;

import com.baomidou.mybatisplus.core.MybatisConfiguration;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.metadata.TableInfoHelper;
import com.xzll.business.dto.response.GroupJoinRequestDTO;
import com.xzll.business.dto.response.PlazaGroupDTO;
import com.xzll.business.entity.mysql.ImGroup;
import com.xzll.business.entity.mysql.ImGroupJoinRequest;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupJoinRequestMapper;
import com.xzll.business.mapper.ImGroupMapper;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.common.pojo.entity.ImUserDO;
import org.apache.ibatis.builder.MapperBuilderAssistant;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.time.LocalDateTime;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertDoesNotThrow;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * PlazaService 单测（D4 群广场）
 *
 * 覆盖：分类纯函数（同城/兴趣）/ 推荐群聚合（字段映射 + 已加入标记）/
 *       自加入（重复加入拒绝 / 软删复活 / 新插入 / 容量上限 / 群不存在）
 */
@ExtendWith(MockitoExtension.class)
class PlazaServiceTest {

    @Mock
    private ImGroupMapper imGroupMapper;

    @Mock
    private ImGroupMemberMapper imGroupMemberMapper;

    @Mock
    private UserGroupCacheService userGroupCacheService;

    @Mock
    private GroupMembersCacheService groupMembersCacheService;

    @Mock
    private ImGroupJoinRequestMapper groupJoinRequestMapper;

    @Mock
    private ImUserMapper userMapper;

    @BeforeAll
    static void initMybatisPlusTableInfo() {
        // 无 Spring 上下文下初始化实体元数据，供 LambdaQueryWrapper 解析列名
        TableInfoHelper.initTableInfo(new MapperBuilderAssistant(new MybatisConfiguration(), ""), ImGroup.class);
        TableInfoHelper.initTableInfo(new MapperBuilderAssistant(new MybatisConfiguration(), ""), ImGroupMember.class);
        TableInfoHelper.initTableInfo(new MapperBuilderAssistant(new MybatisConfiguration(), ""), ImGroupJoinRequest.class);
        TableInfoHelper.initTableInfo(new MapperBuilderAssistant(new MybatisConfiguration(), ""), ImUserDO.class);
    }

    @InjectMocks
    private PlazaService service;

    // ---------- 分类纯函数 ----------

    @Test
    void classifyCategory_cityKeywords_toCity() {
        assertEquals("city", PlazaService.classifyCategory("深圳 · 周末徒步群"));
        assertEquals("city", PlazaService.classifyCategory("北京租房交流群"));
        assertEquals("city", PlazaService.classifyCategory("同城二手闲置"));
    }

    @Test
    void classifyCategory_others_toInterest() {
        assertEquals("interest", PlazaService.classifyCategory("游戏开黑基地"));
        assertEquals("interest", PlazaService.classifyCategory("摄影交流圈"));
        assertEquals("interest", PlazaService.classifyCategory(null));
        assertEquals("interest", PlazaService.classifyCategory(""));
    }

    // ---------- 推荐群聚合 ----------

    private ImGroup group(String id, String name, int count) {
        ImGroup g = new ImGroup();
        g.setGroupId(id);
        g.setGroupName(name);
        g.setCurrentCount(count);
        g.setStatus(1);
        return g;
    }

    @Test
    void listRecommendedGroups_mapsFieldsAndJoinedFlag() {
        ImGroup g1 = group("g1", "深圳 · 周末徒步群", 128);
        ImGroup g2 = group("g2", "摄影交流圈", 89);
        when(imGroupMapper.selectList(any(LambdaQueryWrapper.class)))
                .thenReturn(List.of(g1, g2));

        ImGroupMember m1 = new ImGroupMember();
        m1.setGroupId("g1");
        m1.setStatus(1);
        when(imGroupMemberMapper.selectList(any(LambdaQueryWrapper.class)))
                .thenReturn(List.of(m1));

        List<PlazaGroupDTO> result = service.listRecommendedGroups("u1");

        assertEquals(2, result.size());
        assertEquals("city", result.get(0).getCategory());
        assertTrue(result.get(0).getJoined());
        assertEquals(128, result.get(0).getMemberCount());
        assertEquals("interest", result.get(1).getCategory());
        assertFalse(result.get(1).getJoined());
        assertEquals(0, result.get(1).getOnlineCount()); // 预留字段，暂未接入在线统计
    }

    @Test
    void listRecommendedGroups_nullUserId_noJoinedQuery() {
        when(imGroupMapper.selectList(any(LambdaQueryWrapper.class)))
                .thenReturn(List.of(group("g1", "深圳 · 骑行搭子", 64)));

        List<PlazaGroupDTO> result = service.listRecommendedGroups(null);

        assertEquals(1, result.size());
        assertFalse(result.get(0).getJoined());
        verify(imGroupMemberMapper, never()).selectList(any(LambdaQueryWrapper.class));
    }

    // ---------- 入群申请（审核制） ----------

    private ImGroupMember member(String groupId, String userId, int status) {
        ImGroupMember m = new ImGroupMember();
        m.setGroupId(groupId);
        m.setUserId(userId);
        m.setStatus(status);
        return m;
    }

    private ImGroupJoinRequest joinRequest(String requestId, String groupId, String userId, int status) {
        ImGroupJoinRequest r = new ImGroupJoinRequest();
        r.setRequestId(requestId);
        r.setGroupId(groupId);
        r.setUserId(userId);
        r.setStatus(status);
        r.setCreateTime(LocalDateTime.now());
        return r;
    }

    @Test
    void createJoinRequest_groupNotFound_throws() {
        when(imGroupMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(null);

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> service.createJoinRequest("g9", "u1", null));
        assertTrue(ex.getMessage().contains("群组不存在"));
        verify(groupJoinRequestMapper, never()).insert(any());
    }

    @Test
    void createJoinRequest_alreadyActiveMember_throws() {
        ImGroup g = group("g1", "深圳 · 周末徒步群", 128);
        when(imGroupMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(g);
        when(imGroupMemberMapper.selectOne(any(LambdaQueryWrapper.class)))
                .thenReturn(member("g1", "u1", 1));

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> service.createJoinRequest("g1", "u1", null));
        assertTrue(ex.getMessage().contains("已加入"));
        verify(groupJoinRequestMapper, never()).insert(any());
    }

    @Test
    void createJoinRequest_pendingExists_throws() {
        ImGroup g = group("g1", "深圳 · 周末徒步群", 128);
        when(imGroupMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(g);
        // 第一次 selectOne 查成员（无），第二次查待审申请（有）
        when(imGroupMemberMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(null);
        when(groupJoinRequestMapper.selectOne(any(LambdaQueryWrapper.class)))
                .thenReturn(joinRequest("r1", "g1", "u1", 0));

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> service.createJoinRequest("g1", "u1", "想加群"));
        assertTrue(ex.getMessage().contains("等待群主确认"));
        verify(groupJoinRequestMapper, never()).insert(any());
    }

    @Test
    void createJoinRequest_success_insertsPending() {
        ImGroup g = group("g1", "深圳 · 周末徒步群", 128);
        when(imGroupMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(g);
        when(imGroupMemberMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(null);
        when(groupJoinRequestMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(null);

        String requestId = service.createJoinRequest("g1", "u1", "想加群");

        assertNotNull(requestId);
        ArgumentCaptor<ImGroupJoinRequest> captor = ArgumentCaptor.forClass(ImGroupJoinRequest.class);
        verify(groupJoinRequestMapper, times(1)).insert(captor.capture());
        assertEquals(0, captor.getValue().getStatus());
        assertEquals("g1", captor.getValue().getGroupId());
        assertEquals("u1", captor.getValue().getUserId());
        assertEquals("想加群", captor.getValue().getMessage());
        // 申请阶段不动成员表
        verify(imGroupMemberMapper, never()).insert(any());
        verify(imGroupMapper, never()).incrementCurrentCount(anyString(), anyInt());
    }

    // ---------- 群主审批 ----------

    private ImGroup ownedGroup(String id, String name, String ownerId) {
        ImGroup g = group(id, name, 10);
        g.setOwnerId(ownerId);
        g.setMaxMemberCount(500);
        return g;
    }

    @Test
    void handleJoinRequest_approve_addsMemberAndMarksApproved() {
        ImGroup g = ownedGroup("g1", "徒步群", "owner1");
        // imGroupMapper.selectOne 被调用两次：审批时 requireGroupOwner、addMemberToGroup
        when(imGroupMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(g, g);
        when(groupJoinRequestMapper.selectOne(any(LambdaQueryWrapper.class)))
                .thenReturn(joinRequest("r1", "g1", "u1", 0));
        when(imGroupMemberMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(null);

        boolean result = service.handleJoinRequest("owner1", "r1", true);

        assertTrue(result);
        verify(imGroupMemberMapper, times(1)).insert(any(ImGroupMember.class));
        verify(imGroupMapper, times(1)).incrementCurrentCount("g1", 1);
        ArgumentCaptor<ImGroupJoinRequest> captor = ArgumentCaptor.forClass(ImGroupJoinRequest.class);
        verify(groupJoinRequestMapper, times(1)).updateById(captor.capture());
        assertEquals(1, captor.getValue().getStatus());
        assertNotNull(captor.getValue().getHandleTime());
    }

    @Test
    void handleJoinRequest_reject_onlyMarksStatus() {
        ImGroup g = ownedGroup("g1", "徒步群", "owner1");
        when(imGroupMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(g);
        when(groupJoinRequestMapper.selectOne(any(LambdaQueryWrapper.class)))
                .thenReturn(joinRequest("r1", "g1", "u1", 0));

        service.handleJoinRequest("owner1", "r1", false);

        verify(imGroupMemberMapper, never()).insert(any());
        ArgumentCaptor<ImGroupJoinRequest> captor = ArgumentCaptor.forClass(ImGroupJoinRequest.class);
        verify(groupJoinRequestMapper, times(1)).updateById(captor.capture());
        assertEquals(2, captor.getValue().getStatus());
    }

    @Test
    void handleJoinRequest_notOwner_throws() {
        ImGroup g = ownedGroup("g1", "徒步群", "owner1");
        when(imGroupMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(g);
        when(groupJoinRequestMapper.selectOne(any(LambdaQueryWrapper.class)))
                .thenReturn(joinRequest("r1", "g1", "u1", 0));

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> service.handleJoinRequest("u2", "r1", true));
        assertTrue(ex.getMessage().contains("只有群主或管理员"));
        verify(groupJoinRequestMapper, never()).updateById(any());
        verify(imGroupMemberMapper, never()).insert(any());
    }

    @Test
    void handleJoinRequest_alreadyHandled_throws() {
        when(groupJoinRequestMapper.selectOne(any(LambdaQueryWrapper.class)))
                .thenReturn(joinRequest("r1", "g1", "u1", 1));

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> service.handleJoinRequest("owner1", "r1", true));
        assertTrue(ex.getMessage().contains("已处理"));
        verify(groupJoinRequestMapper, never()).updateById(any());
    }

    @Test
    void listPendingRequests_requiresOwner() {
        ImGroup g = ownedGroup("g1", "徒步群", "owner1");
        when(imGroupMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(g);

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> service.listPendingRequests("u2", "g1"));
        assertTrue(ex.getMessage().contains("只有群主或管理员"));
        verify(groupJoinRequestMapper, never()).selectList(any(LambdaQueryWrapper.class));
    }

    @Test
    void listPendingRequests_mapsFieldsWithNickname() {
        ImGroup g = ownedGroup("g1", "徒步群", "owner1");
        when(imGroupMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(g);
        when(groupJoinRequestMapper.selectList(any(LambdaQueryWrapper.class)))
                .thenReturn(List.of(joinRequest("r1", "g1", "u1", 0)));
        ImUserDO user = new ImUserDO();
        user.setUserId("u1");
        user.setUserFullName("张三");
        when(userMapper.selectList(any(LambdaQueryWrapper.class))).thenReturn(List.of(user));

        List<GroupJoinRequestDTO> result = service.listPendingRequests("owner1", "g1");

        assertEquals(1, result.size());
        assertEquals("张三", result.get(0).getNickname());
        assertEquals("徒步群", result.get(0).getGroupName());
        assertEquals(0, result.get(0).getStatus());
    }

    @Test
    void pendingJoinCount_sumsAcrossOwnedGroups() {
        ImGroup g = ownedGroup("g1", "徒步群", "owner1");
        when(imGroupMapper.selectList(any(LambdaQueryWrapper.class))).thenReturn(List.of(g));
        when(groupJoinRequestMapper.selectCount(any(LambdaQueryWrapper.class))).thenReturn(3L);

        assertEquals(3L, service.pendingJoinCount("owner1"));
    }

    @Test
    void pendingJoinCount_noOwnedGroup_returnsZero() {
        when(imGroupMapper.selectList(any(LambdaQueryWrapper.class))).thenReturn(List.of());

        assertEquals(0L, service.pendingJoinCount("owner1"));
        verify(groupJoinRequestMapper, never()).selectCount(any(LambdaQueryWrapper.class));
    }

    // ---------- 落成员（复用原 joinGroup 逻辑） ----------

    @Test
    void addMemberToGroup_reviveSoftDeletedMember() {
        ImGroup g = group("g1", "深圳 · 周末徒步群", 128);
        g.setMaxMemberCount(500);
        when(imGroupMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(g);
        // 曾退出（status=2），重新加入应复活而不是插入
        when(imGroupMemberMapper.selectOne(any(LambdaQueryWrapper.class)))
                .thenReturn(member("g1", "u1", 2));

        service.addMemberToGroup("g1", "u1");

        verify(imGroupMemberMapper, times(1)).updateById(any(ImGroupMember.class));
        verify(imGroupMemberMapper, never()).insert(any());
        verify(imGroupMapper, times(1)).incrementCurrentCount("g1", 1);
    }

    @Test
    void addMemberToGroup_newMember_insertsAndUpdatesCache() {
        ImGroup g = group("g1", "深圳 · 周末徒步群", 128);
        g.setMaxMemberCount(500);
        when(imGroupMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(g);
        when(imGroupMemberMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(null);

        service.addMemberToGroup("g1", "u1");

        verify(imGroupMemberMapper, times(1)).insert(any(ImGroupMember.class));
        verify(imGroupMapper, times(1)).incrementCurrentCount("g1", 1);
        verify(userGroupCacheService, times(1)).onBatchUserJoinGroup(eq(List.of("u1")), eq("g1"));
        verify(groupMembersCacheService, times(1)).upsertMembers(anyString(), any());
    }

    @Test
    void addMemberToGroup_fullGroup_throws() {
        ImGroup g = group("g1", "深圳 · 周末徒步群", 500);
        g.setMaxMemberCount(500);
        when(imGroupMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(g);
        when(imGroupMemberMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(null);

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> service.addMemberToGroup("g1", "u1"));
        assertTrue(ex.getMessage().contains("已达上限"));
        verify(imGroupMemberMapper, never()).insert(any());
    }
    @Test
    void handleJoinRequest_admin_approves() {
        ImGroup g = ownedGroup("g1", "徒步群", "owner1");
        when(imGroupMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(g);
        when(groupJoinRequestMapper.selectOne(any(LambdaQueryWrapper.class)))
                .thenReturn(joinRequest("r1", "g1", "u1", 0));
        // 管理员成员记录（memberRole=2）
        ImGroupMember admin = new ImGroupMember();
        admin.setGroupId("g1");
        admin.setUserId("admin1");
        admin.setMemberRole(2);
        when(imGroupMemberMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(admin);

        assertDoesNotThrow(() -> service.handleJoinRequest("admin1", "r1", false));
        verify(groupJoinRequestMapper, times(1)).updateById(any());
    }

    @Test
    void handleJoinRequest_plainMember_throws() {
        ImGroup g = ownedGroup("g1", "徒步群", "owner1");
        when(imGroupMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(g);
        when(groupJoinRequestMapper.selectOne(any(LambdaQueryWrapper.class)))
                .thenReturn(joinRequest("r1", "g1", "u1", 0));
        // 普通成员（memberRole=2 查询无命中 → null）
        when(imGroupMemberMapper.selectOne(any(LambdaQueryWrapper.class))).thenReturn(null);

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> service.handleJoinRequest("u2", "r1", true));
        assertTrue(ex.getMessage().contains("只有群主或管理员"));
    }

}
