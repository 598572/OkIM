package com.xzll.business.service.impl;

import com.xzll.business.entity.mysql.ImGroup;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupMapper;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.service.GroupSystemMsgService;
import com.xzll.common.pojo.request.UpdateGroupAO;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 针对 fix-group-profile-at 批次A：ImGroupServiceImpl.updateGroupInfo
 * 覆盖权限（群主/管理员放行，普通成员拒绝）+ 仅更新非 null 字段。
 */
@ExtendWith(MockitoExtension.class)
class ImGroupServiceImplUpdateInfoTest {

    @Mock
    private ImGroupMapper imGroupMapper;

    @Mock
    private ImGroupMemberMapper imGroupMemberMapper;

    @Mock
    private GroupSystemMsgService groupSystemMsgService;

    @InjectMocks
    private ImGroupServiceImpl service;

    @Test
    void updateGroupInfo_owner_updatesProvidedFields() {
        ImGroup imGroup = new ImGroup();
        imGroup.setGroupId("g1");
        imGroup.setGroupName("oldName");
        imGroup.setNotice("oldNotice");
        when(imGroupMapper.selectOne(any())).thenReturn(imGroup);

        ImGroupMember operator = new ImGroupMember();
        operator.setMemberRole(1); // 群主
        when(imGroupMemberMapper.selectOne(any())).thenReturn(operator);
        when(imGroupMapper.updateById(any(ImGroup.class))).thenReturn(1);

        UpdateGroupAO req = new UpdateGroupAO();
        req.setGroupId("g1");
        req.setOperatorId("owner");
        req.setGroupName("newName");
        req.setNotice("newNotice");

        boolean ok = service.updateGroupInfo(req);

        assertTrue(ok);
        ImGroup saved = captureUpdated();
        assertEquals("newName", saved.getGroupName());
        assertEquals("newNotice", saved.getNotice());
    }

    @Test
    void updateGroupInfo_admin_allowed() {
        ImGroup imGroup = new ImGroup();
        imGroup.setGroupId("g1");
        when(imGroupMapper.selectOne(any())).thenReturn(imGroup);

        ImGroupMember operator = new ImGroupMember();
        operator.setMemberRole(2); // 管理员
        when(imGroupMemberMapper.selectOne(any())).thenReturn(operator);
        when(imGroupMapper.updateById(any(ImGroup.class))).thenReturn(1);

        UpdateGroupAO req = new UpdateGroupAO();
        req.setGroupId("g1");
        req.setOperatorId("admin");
        req.setNotice("n");

        boolean ok = service.updateGroupInfo(req);

        assertTrue(ok);
        verify(imGroupMapper).updateById(any(ImGroup.class));
    }

    @Test
    void updateGroupInfo_plainMember_forbidden() {
        ImGroup imGroup = new ImGroup();
        imGroup.setGroupId("g1");
        when(imGroupMapper.selectOne(any())).thenReturn(imGroup);

        ImGroupMember operator = new ImGroupMember();
        operator.setMemberRole(3); // 普通成员
        when(imGroupMemberMapper.selectOne(any())).thenReturn(operator);

        UpdateGroupAO req = new UpdateGroupAO();
        req.setGroupId("g1");
        req.setOperatorId("u");
        req.setNotice("n");

        boolean ok = service.updateGroupInfo(req);

        assertFalse(ok);
        verify(imGroupMapper, never()).updateById(any());
    }

    @Test
    void updateGroupInfo_onlyProvidedFieldsKept() {
        ImGroup imGroup = new ImGroup();
        imGroup.setGroupId("g1");
        imGroup.setGroupName("keepName");
        imGroup.setNotice("oldNotice");
        when(imGroupMapper.selectOne(any())).thenReturn(imGroup);

        ImGroupMember operator = new ImGroupMember();
        operator.setMemberRole(1);
        when(imGroupMemberMapper.selectOne(any())).thenReturn(operator);
        when(imGroupMapper.updateById(any(ImGroup.class))).thenReturn(1);

        UpdateGroupAO req = new UpdateGroupAO();
        req.setGroupId("g1");
        req.setOperatorId("owner");
        req.setNotice("newNotice"); // 仅改公告，不改群名

        boolean ok = service.updateGroupInfo(req);

        assertTrue(ok);
        ImGroup saved = captureUpdated();
        assertEquals("newNotice", saved.getNotice());
        assertEquals("keepName", saved.getGroupName()); // 未被覆盖
    }

    private ImGroup captureUpdated() {
        ArgumentCaptor<ImGroup> captor = ArgumentCaptor.forClass(ImGroup.class);
        verify(imGroupMapper).updateById(captor.capture());
        return captor.getValue();
    }
}
