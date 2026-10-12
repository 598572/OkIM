package com.xzll.business.service;

import com.xzll.business.entity.mongo.ImGroupMemberReadWatermark;
import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * feat-group-read-count-refresh：群已读增量查询（msgId 区间批量算 readCount）。
 * 对应 spec「群已读增量查询接口」——区间查询、发送者排除、500 条上限、非成员拒绝。
 */
@ExtendWith(MockitoExtension.class)
class GroupChatHistoryServiceReadCountsTest {

    @Mock
    private ImGroupMsgRecordService imGroupMsgRecordService;

    @Mock
    private GroupMemberService groupMemberService;

    @Mock
    private ImGroupMsgReadWatermarkService readWatermarkService;

    @InjectMocks
    private GroupChatHistoryService service;

    @SuppressWarnings("unchecked")
    @Test
    void queryGroupReadCounts_returnsRangeReadCounts_excludingSender() {
        String chatId = "100-2-g1";
        when(groupMemberService.selectGroupIdsByUserId("me")).thenReturn(Collections.singletonList("g1"));

        ImGroupMsgRecordMongo m60 = message("60", "sender1");
        ImGroupMsgRecordMongo m90 = message("90", "sender2");
        Map<String, Object> queryResult = new LinkedHashMap<>();
        queryResult.put("messages", Arrays.asList(m60, m90));
        queryResult.put("hasMore", false);
        when(imGroupMsgRecordService.queryGroupReadCountMessages(eq(chatId), eq("60"), eq("100"), eq(501)))
                .thenReturn(queryResult);

        List<ImGroupMemberReadWatermark> watermarks = Arrays.asList(
                watermark("u3", 100L),
                watermark("u4", 80L));
        when(readWatermarkService.findByGroupId("g1")).thenReturn(watermarks);
        when(readWatermarkService.countReadFromWatermarks(watermarks, 60L, "sender1")).thenReturn(2L);
        when(readWatermarkService.countReadFromWatermarks(watermarks, 90L, "sender2")).thenReturn(1L);

        Map<String, Object> result = service.queryGroupReadCounts(chatId, "60", "100", "me");

        List<Map<String, Object>> readCounts = (List<Map<String, Object>>) result.get("readCounts");
        assertEquals(2, readCounts.size());
        assertEquals("60", readCounts.get(0).get("msgId"));
        assertEquals(2L, readCounts.get(0).get("readCount"));
        assertEquals("90", readCounts.get(1).get("msgId"));
        assertEquals(1L, readCounts.get(1).get("readCount"));
        assertFalse((Boolean) result.get("truncated"));
    }

    @Test
    void queryGroupReadCounts_deniesNonMember() {
        when(groupMemberService.selectGroupIdsByUserId("outsider")).thenReturn(Collections.singletonList("g2"));

        Map<String, Object> result = service.queryGroupReadCounts("100-2-g1", "60", "100", "outsider");

        assertEquals(Collections.emptyList(), result.get("readCounts"));
        verify(imGroupMsgRecordService, never()).queryGroupReadCountMessages(
                eq("100-2-g1"), eq("60"), eq("100"), eq(501));
    }

    @Test
    void queryGroupReadCounts_fromAfterTo_returnsEmptyWithoutQuerying() {
        when(groupMemberService.selectGroupIdsByUserId("me")).thenReturn(Collections.singletonList("g1"));

        Map<String, Object> result = service.queryGroupReadCounts("100-2-g1", "100", "60", "me");

        assertEquals(Collections.emptyList(), result.get("readCounts"));
        verify(imGroupMsgRecordService, never()).queryGroupReadCountMessages(
                eq("100-2-g1"), eq("100"), eq("60"), eq(501));
    }

    @SuppressWarnings("unchecked")
    @Test
    void queryGroupReadCounts_marksTruncatedWhenHasMoreThanLimit() {
        String chatId = "100-2-g1";
        when(groupMemberService.selectGroupIdsByUserId("me")).thenReturn(Collections.singletonList("g1"));

        ImGroupMsgRecordMongo m60 = message("60", "sender1");
        Map<String, Object> queryResult = new LinkedHashMap<>();
        queryResult.put("messages", Collections.singletonList(m60));
        queryResult.put("hasMore", true);
        when(imGroupMsgRecordService.queryGroupReadCountMessages(eq(chatId), eq("60"), eq("100"), eq(501)))
                .thenReturn(queryResult);
        when(readWatermarkService.findByGroupId("g1")).thenReturn(Collections.emptyList());
        when(readWatermarkService.countReadFromWatermarks(Collections.emptyList(), 60L, "sender1")).thenReturn(0L);

        Map<String, Object> result = service.queryGroupReadCounts(chatId, "60", "100", "me");

        assertTrue((Boolean) result.get("truncated"));
    }

    private ImGroupMsgRecordMongo message(String msgId, String fromUserId) {
        ImGroupMsgRecordMongo msg = new ImGroupMsgRecordMongo();
        msg.setChatId("100-2-g1");
        msg.setGroupId("g1");
        msg.setMsgId(msgId);
        msg.setFromUserId(fromUserId);
        return msg;
    }

    private ImGroupMemberReadWatermark watermark(String userId, long lastReadMsgId) {
        ImGroupMemberReadWatermark w = new ImGroupMemberReadWatermark();
        w.setGroupId("g1");
        w.setUserId(userId);
        w.setLastReadMsgId(lastReadMsgId);
        return w;
    }
}
