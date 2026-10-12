package com.xzll.business.controller;

import com.xzll.business.service.GroupMemberService;
import com.xzll.business.service.ImGroupService;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.pojo.request.CreateGroupAO;
import org.junit.jupiter.api.Test;
import org.springframework.test.util.ReflectionTestUtils;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

class GroupControllerResponseTest {

    @Test
    void createGroupShouldPutGroupIdIntoData() {
        ImGroupService imGroupService = mock(ImGroupService.class);
        GroupMemberService groupMemberService = mock(GroupMemberService.class);

        when(imGroupService.createGroup(any(CreateGroupAO.class))).thenReturn("group-123");

        GroupController controller = new GroupController() {
            @Override
            protected String getCurrentUserIdWithValidation() {
                return "user-1";
            }
        };
        ReflectionTestUtils.setField(controller, "imGroupService", imGroupService);
        ReflectionTestUtils.setField(controller, "groupMemberService", groupMemberService);

        CreateGroupAO request = new CreateGroupAO();
        request.setGroupName("test-group");

        WebBaseResponse<String> response = controller.createGroup(request);

        assertEquals(1, response.getCode());
        assertEquals("响应成功", response.getMsg());
        assertEquals("group-123", response.getData());
    }

    @Test
    void webBaseResponseStringSuccessShouldUseMsgOverload() {
        WebBaseResponse<String> response = WebBaseResponse.returnResultSuccess("group-123");

        assertEquals(1, response.getCode());
        assertEquals("group-123", response.getMsg());
        assertNull(response.getData());
    }

    /** 已退出/被移除用户访问群资料 → 拒绝（对齐微信：退出后只能看历史消息） */
    @Test
    void getGroupInfo_rejectsNonMember() {
        ImGroupService imGroupService = mock(ImGroupService.class);
        GroupMemberService groupMemberService = mock(GroupMemberService.class);

        when(imGroupService.isActiveMember("g1", "user-1")).thenReturn(false);

        GroupController controller = new GroupController() {
            @Override
            protected String getCurrentUserIdWithValidation() {
                return "user-1";
            }
        };
        ReflectionTestUtils.setField(controller, "imGroupService", imGroupService);
        ReflectionTestUtils.setField(controller, "groupMemberService", groupMemberService);

        WebBaseResponse<com.xzll.common.pojo.dto.GroupDTO> response =
                controller.getGroupInfo("g1");

        assertEquals(-200, response.getCode());
        assertTrue(response.getMsg().contains("不在该群"));
    }
}
