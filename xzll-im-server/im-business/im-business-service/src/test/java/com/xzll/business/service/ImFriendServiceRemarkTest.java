package com.xzll.business.service;

import com.xzll.business.entity.mysql.ImFriendRelation;
import com.xzll.business.mapper.ImFriendRelationMapper;
import com.xzll.business.service.impl.ImFriendServiceImpl;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 好友备注（REQ-NEW-003 备注部分）Service 层单测
 *
 * 验收场景：
 * 1. 设置备注成功：只更新当前用户视角一行（userId=当前用户, friendId=目标），remark 落库
 * 2. 空备注（null/空串/空白串）视为清除：remark 置 null
 * 3. 好友关系不存在：抛 IllegalArgumentException，不落库
 * 4. 更新影响行数为 0：返回 false
 */
@ExtendWith(MockitoExtension.class)
class ImFriendServiceRemarkTest {

    @Mock
    private ImFriendRelationMapper friendRelationMapper;

    @InjectMocks
    private ImFriendServiceImpl imFriendService;

    private ImFriendRelation newRelation(String userId, String friendId) {
        ImFriendRelation relation = new ImFriendRelation();
        relation.setId(1L);
        relation.setUserId(userId);
        relation.setFriendId(friendId);
        relation.setDelFlag(false);
        return relation;
    }

    @Test
    void updateFriendRemark_success_setsRemarkOnCurrentUserRelation() {
        // Arrange：当前用户 1001 视角下 1002 的好友关系存在
        when(friendRelationMapper.selectOne(any())).thenReturn(newRelation("1001", "1002"));
        when(friendRelationMapper.updateById(any())).thenReturn(1);

        // Act
        boolean result = imFriendService.updateFriendRemark("1001", "1002", "妈妈");

        // Assert
        assertTrue(result);
        ArgumentCaptor<ImFriendRelation> captor = ArgumentCaptor.forClass(ImFriendRelation.class);
        verify(friendRelationMapper, times(1)).updateById(captor.capture());
        assertEquals("妈妈", captor.getValue().getRemark(), "remark 必须写入");
        assertEquals("1001", captor.getValue().getUserId(), "只更新当前用户视角的行");
        assertEquals("1002", captor.getValue().getFriendId());
        assertEquals(false, captor.getValue().getDelFlag(), "其他字段不得被改动");
    }

    @Test
    void updateFriendRemark_emptyString_clearsToNull() {
        when(friendRelationMapper.selectOne(any())).thenReturn(newRelation("1001", "1002"));
        when(friendRelationMapper.updateById(any())).thenReturn(1);

        boolean result = imFriendService.updateFriendRemark("1001", "1002", "");

        assertTrue(result);
        ArgumentCaptor<ImFriendRelation> captor = ArgumentCaptor.forClass(ImFriendRelation.class);
        verify(friendRelationMapper, times(1)).updateById(captor.capture());
        assertNull(captor.getValue().getRemark(), "空串视为清除备注");
    }

    @Test
    void updateFriendRemark_blankString_clearsToNull() {
        when(friendRelationMapper.selectOne(any())).thenReturn(newRelation("1001", "1002"));
        when(friendRelationMapper.updateById(any())).thenReturn(1);

        boolean result = imFriendService.updateFriendRemark("1001", "1002", "   ");

        assertTrue(result);
        ArgumentCaptor<ImFriendRelation> captor = ArgumentCaptor.forClass(ImFriendRelation.class);
        verify(friendRelationMapper, times(1)).updateById(captor.capture());
        assertNull(captor.getValue().getRemark(), "空白串视为清除备注");
    }

    @Test
    void updateFriendRemark_nullRemark_clearsToNull() {
        when(friendRelationMapper.selectOne(any())).thenReturn(newRelation("1001", "1002"));
        when(friendRelationMapper.updateById(any())).thenReturn(1);

        boolean result = imFriendService.updateFriendRemark("1001", "1002", null);

        assertTrue(result);
        ArgumentCaptor<ImFriendRelation> captor = ArgumentCaptor.forClass(ImFriendRelation.class);
        verify(friendRelationMapper, times(1)).updateById(captor.capture());
        assertNull(captor.getValue().getRemark(), "null 视为清除备注");
    }

    @Test
    void updateFriendRemark_relationNotExists_throwsIllegalArgument() {
        when(friendRelationMapper.selectOne(any())).thenReturn(null);

        assertThrows(IllegalArgumentException.class,
                () -> imFriendService.updateFriendRemark("1001", "9999", "妈妈"),
                "好友关系不存在时必须抛异常");
        verify(friendRelationMapper, never()).updateById(any());
    }

    @Test
    void updateFriendRemark_updateAffectsZeroRows_returnsFalse() {
        when(friendRelationMapper.selectOne(any())).thenReturn(newRelation("1001", "1002"));
        when(friendRelationMapper.updateById(any())).thenReturn(0);

        boolean result = imFriendService.updateFriendRemark("1001", "1002", "妈妈");

        assertFalse(result, "更新影响行数为 0 时返回 false");
    }
}
