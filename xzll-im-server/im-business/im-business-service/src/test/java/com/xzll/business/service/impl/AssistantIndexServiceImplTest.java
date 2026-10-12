package com.xzll.business.service.impl;

import com.xzll.business.config.nacos.AssistantAiConfig;
import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.entity.mysql.AssistantIndexGrant;
import com.xzll.business.entity.mysql.AssistantIndexJob;
import com.xzll.business.mapper.AssistantIndexGrantMapper;
import com.xzll.business.mapper.AssistantIndexJobMapper;
import com.xzll.business.service.AiServiceClient;
import com.xzll.business.service.ConversationSettingsService;
import com.xzll.common.util.msgId.SnowflakeIdService;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Query;
import org.springframework.data.mongodb.core.query.Update;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.HashMap;
import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertDoesNotThrow;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.doReturn;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 索引服务单元测试（CH12-B）。
 *
 * 覆盖：待索引标记的版本单调（乱序旧事件被拒且不炸）、实时取数现场复核撤回转墓碑、
 * 授权撤销拒绝取数、进度回报推进水位并清理已取标记、群公开授权查询。
 */
class AssistantIndexServiceImplTest {

    private AssistantIndexServiceImpl service;
    private AssistantIndexGrantMapper grantMapper;
    private AssistantIndexJobMapper jobMapper;
    private MongoTemplate mongoTemplate;

    private static final String COLLECTION = AssistantIndexServiceImpl.PENDING_COLLECTION;

    @BeforeAll
    static void initTableInfo() {
        com.baomidou.mybatisplus.core.metadata.TableInfoHelper.initTableInfo(
                new org.apache.ibatis.builder.MapperBuilderAssistant(
                        new com.baomidou.mybatisplus.core.MybatisConfiguration(), ""),
                AssistantIndexGrant.class);
        com.baomidou.mybatisplus.core.metadata.TableInfoHelper.initTableInfo(
                new org.apache.ibatis.builder.MapperBuilderAssistant(
                        new com.baomidou.mybatisplus.core.MybatisConfiguration(), ""),
                AssistantIndexJob.class);
    }

    @BeforeEach
    void setUp() {
        service = new AssistantIndexServiceImpl();
        grantMapper = mock(AssistantIndexGrantMapper.class);
        jobMapper = mock(AssistantIndexJobMapper.class);
        mongoTemplate = mock(MongoTemplate.class);

        ReflectionTestUtils.setField(service, "grantMapper", grantMapper);
        ReflectionTestUtils.setField(service, "jobMapper", jobMapper);
        ReflectionTestUtils.setField(service, "mongoTemplate", mongoTemplate);
        ReflectionTestUtils.setField(service, "aiServiceClient", mock(AiServiceClient.class));
        ReflectionTestUtils.setField(service, "aiConfig", new AssistantAiConfig());
        ReflectionTestUtils.setField(service, "snowflakeIdService",
                mock(SnowflakeIdService.class));
        ReflectionTestUtils.setField(service, "conversationSettingsService",
                mock(ConversationSettingsService.class));
    }

    private AssistantIndexGrant activeGrant() {
        AssistantIndexGrant grant = new AssistantIndexGrant();
        grant.setId(555L);
        grant.setGrantType(AssistantIndexGrant.TYPE_GROUP_PUBLIC);
        grant.setUserId("888");
        grant.setChatId("100-2-9");
        grant.setChatType("GROUP");
        grant.setStatus(AssistantIndexGrant.STATUS_ACTIVE);
        grant.setVisibleFromMs(1000L);
        return grant;
    }

    private AssistantIndexJob runningJob() {
        AssistantIndexJob job = new AssistantIndexJob();
        job.setId(1L);
        job.setGrantId(555L);
        job.setJobType(AssistantIndexJob.TYPE_REALTIME);
        job.setStatus(AssistantIndexJob.STATUS_RUNNING);
        job.setDispatchAttempts(1);
        return job;
    }

    // ------------------------------------------------------------ 版本单调

    @Test
    @SuppressWarnings({"unchecked", "rawtypes"})
    void markPending_staleVersionCannotOverwrite() {
        when(grantMapper.selectList(any())).thenReturn(List.of(activeGrant()));
        when(mongoTemplate.updateFirst(any(Query.class), any(Update.class), eq(COLLECTION)))
                .thenReturn(com.mongodb.client.result.UpdateResult.acknowledged(0, 0L, null));

        // 1) 新版本墓碑（v2）先落库
        service.handleInvalidate("100-2-9", "GROUP", "m1", 2000L, 2L);
        ArgumentCaptor<Map> first = ArgumentCaptor.forClass(Map.class);
        verify(mongoTemplate).insert(first.capture(), eq(COLLECTION));
        assertEquals(2L, ((Number) first.getValue().get("version")).longValue());
        assertEquals(Boolean.TRUE, first.getValue().get("tombstone"));

        // 2) 乱序旧事件（v1）到达：insert 撞 _id 唯一键被拒，且不得抛出（不炸主链路）
        doThrow(new org.springframework.dao.DuplicateKeyException("dup")).when(mongoTemplate)
                .insert(any(Map.class), eq(COLLECTION));
        assertDoesNotThrow(() ->
                service.handleNotify("100-2-9", "GROUP", "m1", 2000L, 1L));
        ArgumentCaptor<Map> stale = ArgumentCaptor.forClass(Map.class);
        verify(mongoTemplate, org.mockito.Mockito.times(2)).insert(stale.capture(), eq(COLLECTION));
        assertEquals(1L, ((Number) stale.getValue().get("version")).longValue(),
                "被拒的是旧版本事件（其 insert 失败，库中仍保持 v2 墓碑）");
    }

    // ------------------------------------------------------------ 实时取数

    @Test
    @SuppressWarnings({"unchecked", "rawtypes"})
    void fetch_realtimeMarksWithdrawnAsTombstone() {
        when(jobMapper.selectById(1L)).thenReturn(runningJob());
        when(grantMapper.selectById(555L)).thenReturn(activeGrant());

        Map<String, Object> marker = new HashMap<>();
        marker.put("grantId", 555L);
        marker.put("msgId", "m1");
        marker.put("version", 2L);
        marker.put("tombstone", false);
        marker.put("status", "PENDING");
        doReturn(List.of(marker)).when(mongoTemplate)
                .find(any(Query.class), any(Class.class), eq(COLLECTION));
        // 现场复核：消息已撤回（两个实体查询都为空）
        when(mongoTemplate.findOne(any(Query.class), eq(ImGroupMsgRecordMongo.class)))
                .thenReturn(null);
        when(mongoTemplate.findOne(any(Query.class), eq(ImC2CMsgRecordMongo.class)))
                .thenReturn(null);

        Map<String, Object> page = service.fetchIndexPage(1L, null, null, 100);

        List<Map<String, Object>> items = (List<Map<String, Object>>) page.get("items");
        assertEquals(1, items.size());
        assertEquals("WITHDRAWN", items.get(0).get("status"),
                "已撤回消息必须转墓碑，不得给模型正文（乱序不能复活）");
        // 标记置 FETCHED
        verify(mongoTemplate).updateFirst(any(Query.class), any(Update.class), eq(COLLECTION));
    }

    @Test
    void fetch_revokedGrantRejected() {
        when(jobMapper.selectById(1L)).thenReturn(runningJob());
        AssistantIndexGrant revoked = activeGrant();
        revoked.setStatus(AssistantIndexGrant.STATUS_REVOKED);
        when(grantMapper.selectById(555L)).thenReturn(revoked);

        assertThrows(IllegalStateException.class,
                () -> service.fetchIndexPage(1L, null, null, 100));
    }

    @Test
    @SuppressWarnings("unchecked")
    void progress_succeededAdvancesWatermarkAndClearsFetched() {
        when(jobMapper.selectById(1L)).thenReturn(runningJob());

        service.reportProgress(1L, "SUCCEEDED", 9000L, "m9", 12, null);

        verify(grantMapper).update(any(), any());
        verify(mongoTemplate).remove(any(Query.class), eq(COLLECTION));
    }

    // ------------------------------------------------------------ 群授权

    @Test
    void groupGrantId_activeGrantReturned() {
        AssistantIndexGrant grant = activeGrant();
        when(grantMapper.selectOne(any())).thenReturn(grant);
        assertEquals("555", service.getActiveGroupGrantId("100-2-9"));
    }

    @Test
    void groupGrantId_noneReturnsNull() {
        when(grantMapper.selectOne(any())).thenReturn(null);
        assertNull(service.getActiveGroupGrantId("100-2-9"));
    }

    // ------------------------------------------------------------ E-UX：回填起点与清空水位同口径（2026-10-07）

    @Test
    @SuppressWarnings({"unchecked", "rawtypes"})
    void backfill_personalStartRespectsClearTime_notJustVisibleFrom() {
        // 个人授权 visibleFrom=0 但 clearTime 更晚：回填起点必须是 clearTime+1，
        // 清空前的消息不得进向量（检索命中却在授权复核被剔，挤占 top）
        AssistantIndexGrant grant = new AssistantIndexGrant();
        grant.setId(777L);
        grant.setGrantType(AssistantIndexGrant.TYPE_PERSONAL);
        grant.setUserId("146537663488");
        grant.setChatId("100-2-2086653373098102785");
        grant.setChatType("GROUP");
        grant.setStatus(AssistantIndexGrant.STATUS_ACTIVE);
        grant.setVisibleFromMs(0L);

        ConversationSettingsService settings =
                mock(ConversationSettingsService.class);
        when(settings.getClearTime("146537663488", "100-2-2086653373098102785"))
                .thenReturn(1791265913625L);
        ReflectionTestUtils.setField(service, "conversationSettingsService", settings);

        when(jobMapper.selectById(777L)).thenReturn(runningBackfillJob(777L));
        when(grantMapper.selectById(777L)).thenReturn(grant);
        when(mongoTemplate.find(any(Query.class), any(Class.class)))
                .thenReturn(java.util.List.of());

        service.fetchIndexPage(777L, null, null, 100);

        ArgumentCaptor<Query> q = ArgumentCaptor.forClass(Query.class);
        verify(mongoTemplate).find(q.capture(), any(Class.class));
        String doc = q.getValue().getQueryObject().toJson();
        org.junit.jupiter.api.Assertions.assertTrue(
                doc.contains(String.valueOf(1791265913626L)),
                "回填查询起点须为 clearTime+1: " + doc);
    }

    @Test
    @SuppressWarnings({"unchecked", "rawtypes"})
    void backfill_groupPublicStartKeepsVisibleFrom_noClearTimeLookup() {
        // 群公开授权不受个人清空水位影响：起点仍为 visibleFrom，且不查清空水位
        AssistantIndexGrant grant = activeGrant(); // visibleFrom=1000
        ConversationSettingsService settings =
                mock(ConversationSettingsService.class);
        ReflectionTestUtils.setField(service, "conversationSettingsService", settings);

        when(jobMapper.selectById(555L)).thenReturn(runningBackfillJob(555L));
        when(grantMapper.selectById(555L)).thenReturn(grant);
        when(mongoTemplate.find(any(Query.class), any(Class.class)))
                .thenReturn(java.util.List.of());

        service.fetchIndexPage(555L, null, null, 100);

        ArgumentCaptor<Query> q = ArgumentCaptor.forClass(Query.class);
        verify(mongoTemplate).find(q.capture(), any(Class.class));
        String doc = q.getValue().getQueryObject().toJson();
        org.junit.jupiter.api.Assertions.assertTrue(doc.contains("1000"),
                "群公开授权回填起点=visibleFrom: " + doc);
        verify(settings, never()).getClearTime(any(), any());
    }

    private AssistantIndexJob runningBackfillJob(long grantId) {
        AssistantIndexJob job = new AssistantIndexJob();
        job.setId(1L);
        job.setGrantId(grantId);
        job.setJobType(AssistantIndexJob.TYPE_BACKFILL);
        job.setStatus(AssistantIndexJob.STATUS_RUNNING);
        job.setDispatchAttempts(1);
        return job;
    }
}
