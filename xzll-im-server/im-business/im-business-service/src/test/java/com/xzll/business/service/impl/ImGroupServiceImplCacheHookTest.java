package com.xzll.business.service.impl;

import com.xzll.business.entity.mysql.ImGroup;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupMapper;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.service.GroupMemberService;
import com.xzll.business.service.GroupMembersCacheService;
import com.xzll.business.service.GroupInfoCacheService;
import com.xzll.business.service.GroupSystemMsgService;
import com.xzll.business.service.UserGroupCacheService;
import com.xzll.common.pojo.request.AddGroupMemberAO;
import com.xzll.common.pojo.request.CreateGroupAO;
import com.xzll.common.util.msgId.SnowflakeIdService;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * feat-group-permissions 1.1：群成员变更时同步写 group:members:{groupId} 缓存。
 *
 * 钉死四个成员变更点都会刷新角色缓存——这是撤回他人 bug 修复的一致性保障：
 * 缓存必须随成员变化保持新鲜，im-connect 的 getGroupRole 才能命中正确角色。
 */
@ExtendWith(MockitoExtension.class)
class ImGroupServiceImplCacheHookTest {

    private static final String GROUP_ID = "1001";
    private static final String OWNER_ID = "owner";

    @Mock
    private ImGroupMapper imGroupMapper;
    @Mock
    private ImGroupMemberMapper imGroupMemberMapper;
    @Mock
    private GroupMemberService groupMemberService;
    @Mock
    private SnowflakeIdService snowflakeIdService;
    @Mock
    private UserGroupCacheService userGroupCacheService;
    @Mock
    private GroupMembersCacheService groupMembersCacheService;
    @Mock
    private GroupInfoCacheService groupInfoCacheService;

    @Mock
    private GroupSystemMsgService groupSystemMsgService;

    @InjectMocks
    private ImGroupServiceImpl service;

    @Test
    void createGroup_writesRoleCacheForAllMembers() {
        CreateGroupAO req = new CreateGroupAO();
        req.setGroupName("g");
        req.setOwnerId(OWNER_ID);
        req.setMemberIds(List.of("m1", "m2"));

        when(snowflakeIdService.generateSimpleMessageId()).thenReturn(GROUP_ID);
        when(groupMemberService.batchAddGroupMembers(eq(GROUP_ID), anyList(), eq(OWNER_ID))).thenReturn(3);

        service.createGroup(req);

        ArgumentCaptor<Map<String, Integer>> captor = ArgumentCaptor.forClass(Map.class);
        verify(groupMembersCacheService).upsertMembers(eq(GROUP_ID), captor.capture());
        Map<String, Integer> map = captor.getValue();
        assertEquals(1, map.get(OWNER_ID)); // 群主
        assertEquals(3, map.get("m1"));     // 普通成员
        assertEquals(3, map.get("m2"));
    }

    @Test
    void addGroupMembers_writesRoleCacheForNewMembers() {
        ImGroup group = new ImGroup();
        group.setGroupId(GROUP_ID);
        group.setStatus(1);
        group.setMaxMemberCount(500);
        group.setCurrentCount(0);
        when(imGroupMapper.selectOne(any())).thenReturn(group);
        when(imGroupMemberMapper.selectList(any())).thenReturn(Collections.emptyList());

        AddGroupMemberAO req = new AddGroupMemberAO();
        req.setGroupId(GROUP_ID);
        req.setMemberIds(new ArrayList<>(List.of("m1", "m2")));
        // operatorId 留空，跳过操作人校验，聚焦缓存写入断言

        service.addGroupMembers(req);

        ArgumentCaptor<Map<String, Integer>> captor = ArgumentCaptor.forClass(Map.class);
        verify(groupMembersCacheService).upsertMembers(eq(GROUP_ID), captor.capture());
        Map<String, Integer> map = captor.getValue();
        assertEquals(3, map.get("m1")); // 新成员默认普通成员
        assertEquals(3, map.get("m2"));
    }

    /** 软删成员（status=0）重新添加：复活而不是 INSERT（uk_group_user 唯一键冲突回归） */
    @Test
    void addGroupMembers_revivesSoftDeletedMember() {
        ImGroup group = new ImGroup();
        group.setGroupId(GROUP_ID);
        group.setStatus(1);
        group.setMaxMemberCount(500);
        group.setCurrentCount(0);
        when(imGroupMapper.selectOne(any())).thenReturn(group);

        ImGroupMember inactive = new ImGroupMember();
        inactive.setId(1L);
        inactive.setGroupId(GROUP_ID);
        inactive.setUserId("m1");
        inactive.setStatus(0);
        when(imGroupMemberMapper.selectList(any())).thenReturn(List.of(inactive));
        when(imGroupMemberMapper.updateById(any())).thenReturn(1);
        when(imGroupMapper.incrementCurrentCount(eq(GROUP_ID), eq(1))).thenReturn(1);

        AddGroupMemberAO req = new AddGroupMemberAO();
        req.setGroupId(GROUP_ID);
        req.setMemberIds(new ArrayList<>(List.of("m1")));

        int count = service.addGroupMembers(req);

        assertEquals(1, count, "软删成员复活应计为成功添加 1 人");
        ArgumentCaptor<ImGroupMember> captor = ArgumentCaptor.forClass(ImGroupMember.class);
        verify(imGroupMemberMapper).updateById(captor.capture());
        assertEquals(1, captor.getValue().getStatus(), "复活后 status 必须为 1");
        // 复活成员也要刷新角色缓存
        ArgumentCaptor<Map<String, Integer>> roleCaptor = ArgumentCaptor.forClass(Map.class);
        verify(groupMembersCacheService).upsertMembers(eq(GROUP_ID), roleCaptor.capture());
        assertEquals(3, roleCaptor.getValue().get("m1"));
    }

    @Test
    void quitGroup_removesFromRoleCache() {
        ImGroup group = new ImGroup();
        group.setGroupId(GROUP_ID);
        group.setOwnerId(OWNER_ID);
        group.setStatus(1);
        when(imGroupMapper.selectOne(any())).thenReturn(group);
        ImGroupMember member = new ImGroupMember();
        member.setUserId("victim");
        member.setStatus(1);
        when(imGroupMemberMapper.selectOne(any())).thenReturn(member);
        when(imGroupMemberMapper.updateById(any())).thenReturn(1);

        boolean ok = service.quitGroup(GROUP_ID, "victim");

        assertTrue(ok);
        verify(groupMembersCacheService).removeMembers(GROUP_ID, List.of("victim"));
    }

    @Test
    void dissolveGroup_clearsRoleCache() {
        ImGroup group = new ImGroup();
        group.setGroupId(GROUP_ID);
        group.setOwnerId(OWNER_ID);
        group.setStatus(1);
        when(imGroupMapper.selectOne(any())).thenReturn(group);
        when(imGroupMapper.updateById(any())).thenReturn(1);
        ImGroupMember m = new ImGroupMember();
        m.setUserId("victim");
        when(imGroupMemberMapper.selectList(any())).thenReturn(List.of(m));

        boolean ok = service.dissolveGroup(GROUP_ID, OWNER_ID);

        assertTrue(ok);
        verify(groupMembersCacheService).dissolveGroup(GROUP_ID);
    }
}
