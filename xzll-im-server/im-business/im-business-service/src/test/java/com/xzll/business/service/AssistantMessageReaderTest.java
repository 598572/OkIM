package com.xzll.business.service;

import com.xzll.business.entity.mysql.AssistantTask;
import com.mongodb.BasicDBObject;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.data.domain.Sort;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Query;

import java.util.HashMap;
import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

/**
 * R1 返工：助手原文读取统一边界。
 *
 * 四条路径（fetchPage/keywordSearch/readByMsgIds/readContext）必须施加同一边界：
 * 时间范围、清空历史水位、任务上界、撤回过滤。测试以捕获 Mongo Query 的序列化
 * 条件做断言（上界/范围/水位以独特数值定位，避免脆弱的字段匹配）。
 */
class AssistantMessageReaderTest {

    private static final long T1 = 1_700_000_000_000L;      // 范围起点
    private static final long T2 = 1_700_000_864_000L;      // 范围终点（-exclusive）
    private static final long UPPER_T = 1_700_000_500_000L; // 任务上界时间
    private static final String UPPER_MSG = "900";
    private static final long CLEAR_T = 1_700_000_100_000L; // 清空水位（晚于范围起点）

    private MongoTemplate mongoTemplate;
    private ConversationSettingsService conversationSettingsService;
    private GroupMemberService groupMemberService;
    private AssistantMessageReader reader;
    private AssistantTask groupTask;

    @BeforeEach
    void setUp() {
        mongoTemplate = mock(MongoTemplate.class);
        conversationSettingsService = mock(ConversationSettingsService.class);
        groupMemberService = mock(GroupMemberService.class);
        reader = new AssistantMessageReader();
        org.springframework.test.util.ReflectionTestUtils.setField(reader, "mongoTemplate", mongoTemplate);
        org.springframework.test.util.ReflectionTestUtils.setField(reader, "conversationSettingsService", conversationSettingsService);
        org.springframework.test.util.ReflectionTestUtils.setField(reader, "groupMemberService", groupMemberService);
        var imUserMapper = mock(com.xzll.business.mapper.ImUserMapper.class);
        when(imUserMapper.selectList(any())).thenReturn(java.util.List.of());
        org.springframework.test.util.ReflectionTestUtils.setField(reader, "imUserMapper", imUserMapper);

        groupTask = new AssistantTask();
        groupTask.setId(1L);
        groupTask.setUserId("100");
        groupTask.setChatId("100-2-9527");
        groupTask.setTaskType("SUMMARY");
        groupTask.setRangeStartMs(T1);
        groupTask.setRangeEndMs(T2);
        groupTask.setUpperBoundTimeMs(UPPER_T);
        groupTask.setUpperBoundMsgId(UPPER_MSG);
        when(groupMemberService.selectGroupIdsByUserId("100")).thenReturn(List.of("9527"));
        when(conversationSettingsService.getClearTime("100", "100-2-9527")).thenReturn(null);
    }

    private String capturedQueryJson() {
        ArgumentCaptor<Query> captor = ArgumentCaptor.forClass(Query.class);
        org.mockito.Mockito.verify(mongoTemplate)
                .find(captor.capture(), eq(com.xzll.business.entity.mongo.ImGroupMsgRecordMongo.class));
        Query q = captor.getValue();
        Object obj = q.getQueryObject();
        return obj instanceof BasicDBObject dbo ? dbo.toJson() : String.valueOf(obj);
    }

    // ---------------------------------------------------------- 边界纯逻辑

    @Test
    void resolveBounds_clearTimeLiftsStart() {
        when(conversationSettingsService.getClearTime("100", "100-2-9527")).thenReturn(CLEAR_T);
        long[] b = reader.resolveBounds(groupTask);
        assertEquals(CLEAR_T + 1, b[0]);
        assertEquals(T2, b[1]);
    }

    @Test
    void resolveBounds_noClearTimeKeepsRange() {
        long[] b = reader.resolveBounds(groupTask);
        assertEquals(T1, b[0]);
        assertEquals(T2, b[1]);
    }

    // ---------------------------------------------------------- keywordSearch 补上界

    @Test
    void keywordSearch_includesUpperBoundAndWithdraw() {
        when(mongoTemplate.find(any(Query.class), eq(com.xzll.business.entity.mongo.ImGroupMsgRecordMongo.class)))
                .thenReturn(List.of());
        reader.keywordSearch(groupTask, "预算", 10);
        String json = capturedQueryJson();
        assertTrue(json.contains(String.valueOf(UPPER_T)), "keywordSearch 查询必须含任务上界时间: " + json);
        assertTrue(json.contains(UPPER_MSG), "keywordSearch 查询必须含任务上界 msgId: " + json);
        assertTrue(json.contains("withdrawFlag"), "必须含撤回过滤: " + json);
        assertTrue(json.contains("$gte"), "必须含范围起点: " + json);
    }

    // ---------------------------------------------------------- readByMsgIds 补上界

    @Test
    void readByMsgIds_includesUpperBound() {
        when(mongoTemplate.find(any(Query.class), eq(com.xzll.business.entity.mongo.ImGroupMsgRecordMongo.class)))
                .thenReturn(List.of());
        reader.readByMsgIds(groupTask, List.of("111"));
        String json = capturedQueryJson();
        assertTrue(json.contains(String.valueOf(UPPER_T)), "readByMsgIds 查询必须含任务上界时间: " + json);
        assertTrue(json.contains(UPPER_MSG), "readByMsgIds 查询必须含任务上界 msgId: " + json);
    }

    // ---------------------------------------------------------- readContext 目标与窗口边界

    @Test
    void readContext_targetQueryRespectsBounds() {
        when(mongoTemplate.find(any(Query.class), eq(com.xzll.business.entity.mongo.ImGroupMsgRecordMongo.class)))
                .thenReturn(List.of());
        reader.readContext(groupTask, "222", 3, 3);
        String json = capturedQueryJson();
        // 目标查询：chatId+msgId 之外，还必须有范围与撤回过滤
        assertTrue(json.contains("$gte"), "目标查询必须含范围起点: " + json);
        assertTrue(json.contains("withdrawFlag"), "目标查询必须含撤回过滤: " + json);
        assertTrue(json.contains(String.valueOf(UPPER_T)), "目标查询必须含任务上界: " + json);
    }

    @Test
    void readContext_windowQueriesRespectBounds() {
        // 第一次返回目标消息（范围内），后续窗口查询捕获
        com.xzll.business.entity.mongo.ImGroupMsgRecordMongo target =
                new com.xzll.business.entity.mongo.ImGroupMsgRecordMongo();
        target.setMsgId("333");
        target.setMsgCreateTime(T1 + 1000);
        target.setMsgContent("预算120");
        target.setFromUserId("100");
        org.mockito.Mockito.doReturn(List.of(target))
                .when(mongoTemplate).find(any(Query.class), eq(com.xzll.business.entity.mongo.ImGroupMsgRecordMongo.class));
        reader.readContext(groupTask, "333", 5, 5);
        org.mockito.Mockito.verify(mongoTemplate, org.mockito.Mockito.atLeast(3))
                .find(any(Query.class), eq(com.xzll.business.entity.mongo.ImGroupMsgRecordMongo.class));
        ArgumentCaptor<Query> captor = ArgumentCaptor.forClass(Query.class);
        org.mockito.Mockito.verify(mongoTemplate, org.mockito.Mockito.atLeast(1))
                .find(captor.capture(), eq(com.xzll.business.entity.mongo.ImGroupMsgRecordMongo.class));
        for (Query q : captor.getAllValues()) {
            Object obj = q.getQueryObject();
            String json = obj instanceof BasicDBObject dbo ? dbo.toJson() : String.valueOf(obj);
            assertTrue(json.contains("withdrawFlag"), "所有窗口查询必须含撤回过滤: " + json);
        }
    }

    @Test
    void readContext_targetOutsideRangeReturnsEmpty_defenseInDepth() {
        // 目标消息存在但时间在任务范围之前：即便查询条件遗漏，内存复核也必须拒绝
        com.xzll.business.entity.mongo.ImGroupMsgRecordMongo outside =
                new com.xzll.business.entity.mongo.ImGroupMsgRecordMongo();
        outside.setMsgId("444");
        outside.setMsgCreateTime(T1 - 100_000);
        outside.setMsgContent("范围外");
        outside.setFromUserId("100");
        org.mockito.Mockito.doReturn(List.of(outside))
                .when(mongoTemplate).find(any(Query.class), eq(com.xzll.business.entity.mongo.ImGroupMsgRecordMongo.class));
        Map<String, Object> result = reader.readContext(groupTask, "444", 3, 3);
        assertTrue(((Map<?, ?>) result.get("target")).isEmpty(), "范围外目标不得返回");
        assertTrue(((List<?>) result.get("neighbors")).isEmpty(), "范围外目标的邻居不得返回");
    }
}
