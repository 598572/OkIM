package com.xzll.business.service.impl;

import com.xzll.business.entity.mongo.ImGroupMemberReadWatermark;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Query;
import org.springframework.data.mongodb.core.query.Update;

import java.util.Arrays;
import java.util.Collections;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * feat-group-read-count：群消息已读水位线服务。
 * 对应 spec「群消息已读人数可查询」——水位线 upsert + count + find。
 */
@ExtendWith(MockitoExtension.class)
class ImGroupMsgReadWatermarkServiceImplTest {

    @Mock
    private MongoTemplate mongoTemplate;

    @InjectMocks
    private ImGroupMsgReadWatermarkServiceImpl service;

    /** 水位线只增不减：upsert 必须用 $max（而非 set），否则重复上报会回退已读位置 */
    @Test
    void upsertWatermark_usesMaxOperator_soWatermarkOnlyIncreases() {
        service.upsertWatermark("g1", "u1", 100L);

        ArgumentCaptor<Update> updateCaptor = ArgumentCaptor.forClass(Update.class);
        verify(mongoTemplate).upsert(any(Query.class), updateCaptor.capture(), eq(ImGroupMemberReadWatermark.class));
        String json = updateCaptor.getValue().getUpdateObject().toJson();
        assertTrue(json.contains("$max"), "upsert 必须用 $max 保证水位线只增不减: " + json);
        assertTrue(json.contains("lastReadMsgId"), json);
    }

    /** 新文档 setOnInsert 写复合 _id（groupId_userId）+ groupId + userId */
    @Test
    void upsertWatermark_setsCompoundIdAndKeysOnInsert() {
        service.upsertWatermark("g1", "u1", 100L);

        ArgumentCaptor<Update> updateCaptor = ArgumentCaptor.forClass(Update.class);
        verify(mongoTemplate).upsert(any(Query.class), updateCaptor.capture(), eq(ImGroupMemberReadWatermark.class));
        String json = updateCaptor.getValue().getUpdateObject().toJson();
        assertTrue(json.contains("$setOnInsert"), json);
        assertTrue(json.contains("g1_u1"), "_id 应为 groupId_userId: " + json);
    }

    /** count 查询条件：groupId + lastReadMsgId>=msgId + 排除发送者 */
    @Test
    void countReadByMsgId_buildsQueryWithGroupRangeAndExclude() {
        when(mongoTemplate.count(any(Query.class), eq(ImGroupMemberReadWatermark.class))).thenReturn(2L);

        long count = service.countReadByMsgId("g1", 100L, "sender1");

        assertEquals(2L, count);
        ArgumentCaptor<Query> queryCaptor = ArgumentCaptor.forClass(Query.class);
        verify(mongoTemplate).count(queryCaptor.capture(), eq(ImGroupMemberReadWatermark.class));
        String json = queryCaptor.getValue().getQueryObject().toJson();
        assertTrue(json.contains("g1"), json);
        assertTrue(json.contains("sender1"), "必须排除发送者: " + json);
        assertTrue(json.contains("$gte"), "必须按 lastReadMsgId>=msgId 范围查: " + json);
    }

    /** excludeUserId 为 null 时不加排除条件（不抛异常） */
    @Test
    void countReadByMsgId_nullExclude_omitsUserFilter() {
        when(mongoTemplate.count(any(Query.class), eq(ImGroupMemberReadWatermark.class))).thenReturn(5L);

        long count = service.countReadByMsgId("g1", 100L, null);

        assertEquals(5L, count);
    }

    /** findReadUserIds 返回已读成员 userId 列表 */
    @Test
    void findReadUserIds_mapsToUserIdList() {
        ImGroupMemberReadWatermark w1 = new ImGroupMemberReadWatermark();
        w1.setUserId("u2");
        ImGroupMemberReadWatermark w2 = new ImGroupMemberReadWatermark();
        w2.setUserId("u3");
        when(mongoTemplate.find(any(Query.class), eq(ImGroupMemberReadWatermark.class)))
            .thenReturn(Arrays.asList(w1, w2));

        List<String> ids = service.findReadUserIds("g1", 100L, "sender1");

        assertEquals(Arrays.asList("u2", "u3"), ids);
    }

    /** findByGroupId 返回整群水位线（历史接口批量算 readCount） */
    @Test
    void findByGroupId_returnsAllWatermarks() {
        ImGroupMemberReadWatermark w = new ImGroupMemberReadWatermark();
        w.setUserId("u2");
        w.setLastReadMsgId(100L);
        when(mongoTemplate.find(any(Query.class), eq(ImGroupMemberReadWatermark.class)))
            .thenReturn(Collections.singletonList(w));

        List<ImGroupMemberReadWatermark> result = service.findByGroupId("g1");

        assertEquals(1, result.size());
        assertEquals("u2", result.get(0).getUserId());
    }

    /** 内存过滤算已读人数：lastReadMsgId>=msgId 且排除发送者 */
    @Test
    void countReadFromWatermarks_filtersByRangeAndExclude() {
        ImGroupMemberReadWatermark sender = w("sender1", 200L);
        ImGroupMemberReadWatermark reader1 = w("u2", 150L);  // 已读到 150 >= 100 → 已读
        ImGroupMemberReadWatermark reader2 = w("u3", 80L);   // 已读到 80 < 100 → 未读
        ImGroupMemberReadWatermark reader3 = w("u4", 100L);  // 已读到 100 >= 100 → 已读

        long count = service.countReadFromWatermarks(Arrays.asList(sender, reader1, reader2, reader3), 100L, "sender1");

        assertEquals(2L, count); // reader1 + reader3；sender 排除、reader2 未达
    }

    @Test
    void countReadFromWatermarks_emptyList_returnsZero() {
        assertEquals(0L, service.countReadFromWatermarks(Collections.emptyList(), 100L, "sender1"));
    }

    @Test
    void countReadFromWatermarks_nullLastReadMsgId_skipped() {
        ImGroupMemberReadWatermark wm = w("u2", 100L);
        wm.setLastReadMsgId(null); // 无水位线记录 → 不算已读

        assertEquals(0L, service.countReadFromWatermarks(Collections.singletonList(wm), 100L, "sender1"));
    }

    private static ImGroupMemberReadWatermark w(String userId, long lastReadMsgId) {
        ImGroupMemberReadWatermark wm = new ImGroupMemberReadWatermark();
        wm.setUserId(userId);
        wm.setLastReadMsgId(lastReadMsgId);
        return wm;
    }
}
