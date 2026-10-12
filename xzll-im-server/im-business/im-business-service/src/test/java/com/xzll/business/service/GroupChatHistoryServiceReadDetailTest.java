package com.xzll.business.service;

import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.common.pojo.entity.ImUserDO;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.util.*;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.when;

/**
 * feat-group-read-count：群消息已读/未读成员名单分组（钉钉模式详情页）。
 * 对应 spec「群消息已读人数可查询」——名单维度。
 */
@ExtendWith(MockitoExtension.class)
class GroupChatHistoryServiceReadDetailTest {

    @Mock
    private ImGroupMsgRecordService imGroupMsgRecordService;

    @Mock
    private GroupMemberService groupMemberService;

    @Mock
    private ImGroupMsgReadWatermarkService readWatermarkService;

    @Mock
    private ImGroupMemberMapper imGroupMemberMapper;

    @Mock
    private ImUserMapper imUserMapper;

    @InjectMocks
    private GroupChatHistoryService service;

    @SuppressWarnings("unchecked")
    @Test
    void getReadDetail_splitsMembersIntoReadAndUnread_excludingSender() {
        String chatId = "100-2-g1";
        String msgId = "100";

        ImGroupMsgRecordMongo msg = new ImGroupMsgRecordMongo();
        msg.setFromUserId("sender1");
        msg.setMemberCount(4);
        when(imGroupMsgRecordService.getGroupMessageByMsgId(chatId, msgId)).thenReturn(msg);
        when(imGroupMemberMapper.selectMembersByGroupId("g1")).thenReturn(Arrays.asList(
                member("sender1", "发送者"),
                member("u2", "用户2"),
                member("u3", "用户3"),
                member("u4", "用户4")
        ));
        when(imUserMapper.selectList(any())).thenReturn(Arrays.asList(
                user("u2", "用户2", null),
                user("u3", "用户3", null),
                user("u4", "用户4", null)
        ));
        when(readWatermarkService.findReadUserIds(eq("g1"), eq(100L), eq("sender1")))
                .thenReturn(Arrays.asList("u2", "u4"));

        Map<String, Object> result = service.getReadDetail(chatId, msgId);

        assertEquals(2, result.get("readCount"));   // u2、u4
        assertEquals(1, result.get("unreadCount")); // u3
        assertEquals(4, result.get("memberCount"));
        List<Map<String, String>> readUsers = (List<Map<String, String>>) result.get("readUsers");
        assertEquals(2, readUsers.size());
        List<Map<String, String>> unreadUsers = (List<Map<String, String>>) result.get("unreadUsers");
        assertEquals(1, unreadUsers.size());
        assertEquals("u3", unreadUsers.get(0).get("userId"));
    }

    @SuppressWarnings("unchecked")
    @Test
    void getReadDetail_nicknameFallbacksToUserId_whenBlank() {
        ImGroupMsgRecordMongo msg = new ImGroupMsgRecordMongo();
        msg.setFromUserId("sender1");
        msg.setMemberCount(2);
        when(imGroupMsgRecordService.getGroupMessageByMsgId("100-2-g1", "100")).thenReturn(msg);
        when(imGroupMemberMapper.selectMembersByGroupId("g1")).thenReturn(Arrays.asList(
                member("sender1", "发送者"),
                member("u2", null) // 无昵称 → fallback userId
        ));
        when(readWatermarkService.findReadUserIds(eq("g1"), eq(100L), eq("sender1")))
                .thenReturn(Collections.singletonList("u2"));

        Map<String, Object> result = service.getReadDetail("100-2-g1", "100");

        List<Map<String, String>> readUsers = (List<Map<String, String>>) result.get("readUsers");
        assertEquals("u2", readUsers.get(0).get("nickname")); // fallback 到 userId
    }

    private ImGroupMember member(String userId, String nickname) {
        ImGroupMember m = new ImGroupMember();
        m.setUserId(userId);
        m.setNickname(nickname);
        return m;
    }

    private ImUserDO user(String userId, String fullName, String headImage) {
        ImUserDO u = new ImUserDO();
        u.setUserId(userId);
        u.setUserFullName(fullName);
        u.setHeadImage(headImage);
        return u;
    }
}
