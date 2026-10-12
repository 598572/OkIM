package com.xzll.business.controller;

import com.xzll.business.service.GroupMemberService;
import com.xzll.business.service.ImGroupService;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.pojo.request.UpdateGroupAO;
import org.junit.jupiter.api.Test;
import org.springframework.test.util.ReflectionTestUtils;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 针对 fix-group-profile-at 批次A：PUT /api/group/update 端点。
 */
class GroupControllerUpdateTest {

    @Test
    void updateGroup_returnsSuccess_andDelegates_whenServiceOk() {
        ImGroupService imGroupService = mock(ImGroupService.class);
        GroupMemberService groupMemberService = mock(GroupMemberService.class);
        when(imGroupService.updateGroupInfo(any(UpdateGroupAO.class))).thenReturn(true);

        GroupController controller = new GroupController() {
            @Override
            protected String getCurrentUserIdWithValidation() {
                return "user-1";
            }
        };
        ReflectionTestUtils.setField(controller, "imGroupService", imGroupService);
        ReflectionTestUtils.setField(controller, "groupMemberService", groupMemberService);

        UpdateGroupAO request = new UpdateGroupAO();
        request.setGroupId("g1");
        request.setGroupName("newName");

        WebBaseResponse<Boolean> response = controller.updateGroup(request);

        assertEquals(1, response.getCode());
        assertEquals(Boolean.TRUE, response.getData());
        verify(imGroupService).updateGroupInfo(any(UpdateGroupAO.class));
    }
}
