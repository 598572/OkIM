package com.xzll.business.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.xzll.business.config.nacos.AssistantAiConfig;
import com.xzll.business.entity.mysql.AssistantTask;
import com.xzll.business.mapper.AssistantTaskMapper;
import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.common.constant.ImConstant;
import com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Query;
import org.springframework.test.util.ReflectionTestUtils;

import java.time.LocalDateTime;
import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.*;
import static org.mockito.Mockito.*;

/**
 * R3 返工：群回答发布漏发窗口故障注入。
 *
 * 两个注入点：
 * A. 「结果已保存、发布意图未建」——handleCallback 落库 SUCCEEDED 后、publishGroupAnswer
 *    创建意图前崩溃/异常 → 补偿扫描必须识别（publishStatus 为 NULL）并恢复；
 * B. 「已发送、状态未更新」——消息已落库 Mongo 但 publishStatus 仍 PENDING → 补偿只补
 *    状态不重发（未读只增长一次）。
 */
class AssistantGroupAnswerPublisherTest {

    /** 无 Spring 容器的单测需要手动注册表信息，否则 LambdaWrapper 抛 can not find lambda cache */
    @BeforeAll
    static void initTableInfo() {
        for (Class<?> entity : List.of(AssistantTask.class,
                com.xzll.business.entity.mysql.AssistantIndexGrant.class,
                com.xzll.business.entity.mysql.AssistantGroupConfig.class)) {
            // 每个实体独立 MapperBuilderAssistant（Codex 探针同款写法）
            com.baomidou.mybatisplus.core.metadata.TableInfoHelper.initTableInfo(
                    new org.apache.ibatis.builder.MapperBuilderAssistant(
                            new com.baomidou.mybatisplus.core.MybatisConfiguration(), ""),
                    entity);
        }
    }

    private static final ObjectMapper MAPPER = new ObjectMapper();

    private AssistantGroupAnswerPublisher publisher;
    private AssistantTaskMapper taskMapper;
    private RocketMqProducerWrap mq;
    private MongoTemplate mongoTemplate;
    private AssistantAiConfig aiConfig;

    @BeforeEach
    void setUp() {
        publisher = new AssistantGroupAnswerPublisher();
        taskMapper = mock(AssistantTaskMapper.class);
        mq = mock(RocketMqProducerWrap.class);
        mongoTemplate = mock(MongoTemplate.class);
        aiConfig = new AssistantAiConfig();
        aiConfig.setBotUserId("190000000001");
        ReflectionTestUtils.setField(publisher, "taskMapper", taskMapper);
        com.xzll.common.util.msgId.SnowflakeIdService snowflakeIdService =
                mock(com.xzll.common.util.msgId.SnowflakeIdService.class);
        when(snowflakeIdService.generateSimpleMessageId()).thenReturn("888000111");
        ReflectionTestUtils.setField(publisher, "snowflakeIdService", snowflakeIdService);
        ReflectionTestUtils.setField(publisher, "rocketMqProducerWrap", mq);
        ReflectionTestUtils.setField(publisher, "mongoTemplate", mongoTemplate);
        ReflectionTestUtils.setField(publisher, "aiConfig", aiConfig);
        // F03 复核依赖：默认群助手启用 + 本群 GROUP_PUBLIC 授权 ACTIVE + 发起人可访问 + 引用可见
        var configMapper = mock(com.xzll.business.mapper.AssistantGroupConfigMapper.class);
        var grantMapper = mock(com.xzll.business.mapper.AssistantIndexGrantMapper.class);
        var config = new com.xzll.business.entity.mysql.AssistantGroupConfig();
        config.setGroupId("9527");
        config.setEnabled(1);
        when(configMapper.selectOne(any())).thenReturn(config);
        var grant = new com.xzll.business.entity.mysql.AssistantIndexGrant();
        grant.setGrantType(com.xzll.business.entity.mysql.AssistantIndexGrant.TYPE_GROUP_PUBLIC);
        grant.setChatId("100-2-9527");
        grant.setStatus("ACTIVE");
        grant.setVisibleFromMs(0L);
        when(grantMapper.selectOne(any())).thenReturn(grant);
        ReflectionTestUtils.setField(publisher, "groupConfigMapper", configMapper);
        ReflectionTestUtils.setField(publisher, "grantMapper", grantMapper);
        var messageReader = mock(com.xzll.business.service.AssistantMessageReader.class);
        when(messageReader.userCanAccessChat(anyString(), anyString())).thenReturn(true);
        // 默认：请求哪些 msgId 就哪些可见（来源失效场景在用例内覆盖）
        when(messageReader.readByMsgIds(any(AssistantTask.class), anyList()))
                .thenAnswer(inv -> {
                    List<?> ids = inv.getArgument(1);
                    List<Map<String, Object>> out = new java.util.ArrayList<>();
                    for (Object id : ids) {
                        out.add(Map.of("msgId", String.valueOf(id), "msgCreateTime", 1L));
                    }
                    return out;
                });
        ReflectionTestUtils.setField(publisher, "messageReader", messageReader);
        when(mq.sendClusterEvent(anyString(), any(), anyString())).thenReturn(true);
    }

    private AssistantTask groupPublicTask(String publishMsgId, String publishStatus,
                                          String status, String resultJson) {
        AssistantTask task = new AssistantTask();
        task.setId(12345678901L);
        task.setUserId("100");
        task.setChatId("100-2-9527");
        task.setMode(AssistantTask.CHAT_MODE_GROUP_PUBLIC);
        task.setTaskType("QUESTION");
        task.setStatus(status);
        task.setPublishMsgId(publishMsgId);
        task.setPublishStatus(publishStatus);
        task.setUpdatedAt(LocalDateTime.now().minusSeconds(120));
        task.setResultJson(resultJson);
        return task;
    }

    // ------------------------------------------------- 窗口 A：意图未建（NULL 窗口）

    @Test
    void compensate_nullIntent_createsIntentAndPublishes() throws Exception {
        AssistantTask task = groupPublicTask(null, null, AssistantTask.STATUS_SUCCEEDED,
                MAPPER.writeValueAsString(Map.of("answer", "集合地点在西门B口",
                        "citations", List.of(Map.of("msgId", "7001")))));
        when(taskMapper.selectList(any())).thenReturn(List.of(task));
        // publishGroupAnswer 内置 isNull(publishMsgId) 条件更新成功 → 拿到发布权
        when(taskMapper.update(isNull(), any(LambdaUpdateWrapper.class))).thenReturn(1, 1);

        publisher.compensateUnpublishedAnswers();

        ArgumentCaptor<String> topic = ArgumentCaptor.forClass(String.class);
        verify(mq).sendClusterEvent(topic.capture(), any(), eq("100-2-9527"));
        assertEquals("XZLL-GROUPMSG-TOPIC", topic.getValue());
    }

    @Test
    void compensate_nullIntentEmptyAnswer_marksSkipped_notRescannedForever() throws Exception {
        AssistantTask task = groupPublicTask(null, null, AssistantTask.STATUS_SUCCEEDED,
                MAPPER.writeValueAsString(Map.of("answer", "")));
        when(taskMapper.selectList(any())).thenReturn(List.of(task));

        publisher.compensateUnpublishedAnswers();

        verify(mq, never()).sendClusterEvent(anyString(), any(), anyString());
        // SKIPPED 终态更新发生（不重复扫到）
        verify(taskMapper, atLeastOnce()).update(isNull(), any(LambdaUpdateWrapper.class));
    }

    // ------------------------------------------------- 窗口 B：已发送、状态未更新

    @Test
    void compensate_pendingButAlreadySaved_onlyMarksPublished() throws Exception {
        AssistantTask task = groupPublicTask("777", "PENDING", AssistantTask.STATUS_SUCCEEDED,
                MAPPER.writeValueAsString(Map.of("answer", "已回答", "citations", List.of())));
        when(taskMapper.selectList(any())).thenReturn(List.of(task));
        when(mongoTemplate.count(any(Query.class), any(Class.class))).thenReturn(1L); // 已落库

        publisher.compensateUnpublishedAnswers();

        verify(mq, never()).sendClusterEvent(anyString(), any(), anyString());
        ArgumentCaptor<LambdaUpdateWrapper<AssistantTask>> captor =
                ArgumentCaptor.forClass(LambdaUpdateWrapper.class);
        verify(taskMapper).update(isNull(), captor.capture());
        Object publishedValue = captor.getValue().getParamNameValuePairs().values().stream()
                .filter(v -> "PUBLISHED".equals(String.valueOf(v))).findFirst().orElse(null);
        assertNotNull(publishedValue, "只补 PUBLISHED 状态");
    }

    @Test
    void compensate_pendingNotSaved_resendsWithSameMsgId() throws Exception {
        AssistantTask task = groupPublicTask("777", "PENDING", AssistantTask.STATUS_SUCCEEDED,
                MAPPER.writeValueAsString(Map.of("answer", "已回答", "citations", List.of())));
        when(taskMapper.selectList(any())).thenReturn(List.of(task));
        when(mongoTemplate.count(any(Query.class), any(Class.class))).thenReturn(0L); // 未落库

        publisher.compensateUnpublishedAnswers();

        ArgumentCaptor<com.xzll.common.rocketmq.ClusterEvent> eventCaptor =
                ArgumentCaptor.forClass(com.xzll.common.rocketmq.ClusterEvent.class);
        verify(mq).sendClusterEvent(anyString(), eventCaptor.capture(), anyString());
        String payload = eventCaptor.getValue().getData();
        assertTrue(payload.contains("777"), "重发沿用同一稳定回复消息 ID: " + payload);
        assertTrue(payload.contains("已回答"));
    }

    @Test
    void publish_aiAnswerCard_format21_contentJsonWithCitations() throws Exception {
        // M2（作者拍板"每条依据都可点"）：群回答按 msgFormat=21 发布，
        // content=自描述 JSON（text 正文 + citations 逐条人话依据 + fallback 全文）
        AssistantTask task = groupPublicTask("777", "PENDING", AssistantTask.STATUS_SUCCEEDED,
                MAPPER.writeValueAsString(Map.of(
                        "answer_display", "集合地点在西门B口，人均预算120",
                        "citations", List.of(
                                Map.of("msgId", "7001", "summary", "早八点西门B口集合",
                                        "fromNickname", "小周", "msgCreateTime", 1759449600000L),
                                Map.of("msgId", "7002", "summary", "人均预算120元",
                                        "fromNickname", "小王", "msgCreateTime", 1759449660000L)))));
        when(taskMapper.selectList(any())).thenReturn(List.of(task));
        when(mongoTemplate.count(any(Query.class), any(Class.class))).thenReturn(0L); // 未落库→重发

        publisher.compensateUnpublishedAnswers();

        ArgumentCaptor<com.xzll.common.rocketmq.ClusterEvent> eventCaptor =
                ArgumentCaptor.forClass(com.xzll.common.rocketmq.ClusterEvent.class);
        verify(mq).sendClusterEvent(anyString(), eventCaptor.capture(), anyString());
        var ao = MAPPER.readValue(eventCaptor.getValue().getData(),
                com.xzll.common.pojo.request.GroupSendMsgAO.class);
        assertEquals(21, ao.getMsgFormat().intValue(), "群回答走 AI 回答卡格式");
        var card = MAPPER.readTree(ao.getMsgContent());
        assertEquals("集合地点在西门B口，人均预算120", card.path("text").asText(),
                "text=纯正文（新端渲染依据 pill，不再要文字版依据行）");
        var cites = card.path("citations");
        assertEquals(2, cites.size(), "逐条依据都在卡里");
        assertEquals("7001", cites.get(0).path("msgId").asText());
        assertEquals("小周", cites.get(0).path("nickname").asText());
        assertFalse(cites.get(0).path("day").asText("").isEmpty(), "day 人话日期（东八）");
        assertTrue(card.path("fallback").asText().contains("依据："),
                "fallback 保留现状全文（含文字版依据行）作为纯文本形态");
        // reply_info 主依据保留（老端点击跳主依据）
        assertEquals("7001", ao.getReplyToMsgId());
    }


    // ------------------------------------------------- F03：发布前复核授权

    @Test
    void compensate_groupDisabled_marksSkipped_neverPublishes() throws Exception {
        // 生成结果后群助手被停用：两种补偿窗口都不得公开失效内容
        var configMapper = mock(com.xzll.business.mapper.AssistantGroupConfigMapper.class);
        var disabled = new com.xzll.business.entity.mysql.AssistantGroupConfig();
        disabled.setGroupId("9527");
        disabled.setEnabled(0);
        when(configMapper.selectOne(any())).thenReturn(disabled);
        ReflectionTestUtils.setField(publisher, "groupConfigMapper", configMapper);

        AssistantTask nullIntent = groupPublicTask(null, null, AssistantTask.STATUS_SUCCEEDED,
                MAPPER.writeValueAsString(Map.of("answer", "失效内容", "citations", List.of())));
        when(taskMapper.selectList(any())).thenReturn(List.of(nullIntent));

        publisher.compensateUnpublishedAnswers();

        verify(mq, never()).sendClusterEvent(anyString(), any(), anyString());
        verify(taskMapper, atLeastOnce()).update(isNull(), any(LambdaUpdateWrapper.class));
    }

    // ------------------------------------------------- F03（round-3）：发布前来源/发起人/scope 复核

    @Test
    void publish_citationWithdrawn_neverPublishes_marksSkipped() throws Exception {
        // 首次发布：生成后、发布前引用来源被撤回 → 不公开过期文本
        var messageReader = (com.xzll.business.service.AssistantMessageReader)
                org.springframework.test.util.ReflectionTestUtils.getField(publisher, "messageReader");
        when(messageReader.readByMsgIds(any(AssistantTask.class), anyList())).thenReturn(List.of());

        AssistantTask task = groupPublicTask(null, null, AssistantTask.STATUS_SUCCEEDED,
                MAPPER.writeValueAsString(Map.of("answer", "引用已撤回的回答",
                        "citations", List.of(Map.of("msgId", "7001")))));
        when(taskMapper.update(isNull(), any(LambdaUpdateWrapper.class))).thenReturn(1, 1);

        publisher.publishGroupAnswer(task);

        verify(mq, never()).sendClusterEvent(anyString(), any(), anyString());
        verify(messageReader, atLeastOnce()).readByMsgIds(any(AssistantTask.class), anyList());
    }

    @Test
    void publish_initiatorLeftGroup_neverPublishes() throws Exception {
        // 发起人被移出群：生成时合法 ≠ 发布时合法
        var messageReader = (com.xzll.business.service.AssistantMessageReader)
                org.springframework.test.util.ReflectionTestUtils.getField(publisher, "messageReader");
        when(messageReader.userCanAccessChat("100", "100-2-9527")).thenReturn(false);

        AssistantTask task = groupPublicTask(null, null, AssistantTask.STATUS_SUCCEEDED,
                MAPPER.writeValueAsString(Map.of("answer", "回答", "citations", List.of())));
        publisher.publishGroupAnswer(task);

        verify(mq, never()).sendClusterEvent(anyString(), any(), anyString());
    }

    @Test
    void publish_personalGrantMismatched_neverPublishes() throws Exception {
        // scope：登记成 PERSONAL 的授权不是本群公开授权，不得用于群发布
        var grantMapper = mock(com.xzll.business.mapper.AssistantIndexGrantMapper.class);
        var grant = new com.xzll.business.entity.mysql.AssistantIndexGrant();
        grant.setGrantType(com.xzll.business.entity.mysql.AssistantIndexGrant.TYPE_PERSONAL);
        grant.setChatId("100-2-9527");
        grant.setStatus("ACTIVE");
        when(grantMapper.selectOne(any())).thenReturn(grant);
        ReflectionTestUtils.setField(publisher, "grantMapper", grantMapper);

        AssistantTask task = groupPublicTask(null, null, AssistantTask.STATUS_SUCCEEDED,
                MAPPER.writeValueAsString(Map.of("answer", "回答", "citations", List.of())));
        publisher.publishGroupAnswer(task);

        verify(mq, never()).sendClusterEvent(anyString(), any(), anyString());
    }

    @Test
    void publish_grantReenabled_citationsCheckedAgainstNewVisibleFrom() throws Exception {
        // 授权重开：公开边界用授权当前 visibleFromMs（不沿用任务旧起点）
        var grantMapper = mock(com.xzll.business.mapper.AssistantIndexGrantMapper.class);
        var grant = new com.xzll.business.entity.mysql.AssistantIndexGrant();
        grant.setGrantType(com.xzll.business.entity.mysql.AssistantIndexGrant.TYPE_GROUP_PUBLIC);
        grant.setChatId("100-2-9527");
        grant.setStatus("ACTIVE");
        grant.setVisibleFromMs(9_000L); // 重开时刻晚于任务起点 1000
        when(grantMapper.selectOne(any())).thenReturn(grant);
        ReflectionTestUtils.setField(publisher, "grantMapper", grantMapper);
        var messageReader = (com.xzll.business.service.AssistantMessageReader)
                org.springframework.test.util.ReflectionTestUtils.getField(publisher, "messageReader");
        when(messageReader.readByMsgIds(any(AssistantTask.class), anyList())).thenReturn(List.of());

        AssistantTask task = groupPublicTask(null, null, AssistantTask.STATUS_SUCCEEDED,
                MAPPER.writeValueAsString(Map.of("answer", "回答", "citations", List.of(Map.of("msgId", "7001")))));
        task.setRangeStartMs(1000L);
        when(taskMapper.update(isNull(), any(LambdaUpdateWrapper.class))).thenReturn(1, 1);

        publisher.publishGroupAnswer(task);

        ArgumentCaptor<AssistantTask> bound = ArgumentCaptor.forClass(AssistantTask.class);
        verify(messageReader).readByMsgIds(bound.capture(), anyList());
        assertEquals(9_000L, bound.getValue().getRangeStartMs(),
                "核验边界取 max(任务起点, 授权当前 visibleFromMs)");
        verify(mq, never()).sendClusterEvent(anyString(), any(), anyString());
    }

    @Test
    void publish_citationsVisible_publishesNormally() throws Exception {
        // 正常路径：开关+授权+发起人+引用全部通过 → 照常发布
        AssistantTask task = groupPublicTask(null, null, AssistantTask.STATUS_SUCCEEDED,
                MAPPER.writeValueAsString(Map.of("answer", "集合地点在西门B口",
                        "citations", List.of(Map.of("msgId", "7001")))));
        when(taskMapper.update(isNull(), any(LambdaUpdateWrapper.class))).thenReturn(1, 1);

        publisher.publishGroupAnswer(task);

        verify(mq).sendClusterEvent(anyString(), any(), eq("100-2-9527"));
    }

    @Test
    void compensate_pendingCitationWithdrawn_skipsResend() throws Exception {
        // PENDING 窗口重发前来源失效 → SKIPPED，不重发过期文本
        var messageReader = (com.xzll.business.service.AssistantMessageReader)
                org.springframework.test.util.ReflectionTestUtils.getField(publisher, "messageReader");
        when(messageReader.readByMsgIds(any(AssistantTask.class), anyList())).thenReturn(List.of());

        AssistantTask task = groupPublicTask("777", "PENDING", AssistantTask.STATUS_SUCCEEDED,
                MAPPER.writeValueAsString(Map.of("answer", "已回答",
                        "citations", List.of(Map.of("msgId", "7001")))));
        when(taskMapper.selectList(any())).thenReturn(List.of(task));

        publisher.compensateUnpublishedAnswers();

        verify(mq, never()).sendClusterEvent(anyString(), any(), anyString());
    }

    // ------------------------------------------------- round-4：双授权并存选对公开授权

    @Test
    void compensate_thresholdUsesDbClock_notJvmLiteral() {
        // R0-1：补偿扫描阈值必须用 DB 时钟（NOW(3)）——updated_at 由 DB DEFAULT
        // CURRENT_TIMESTAMP 按会话时区写 literal，JVM/容器时区（132 容器曾为 UTC）
        // 参与比较会晚 8 小时命中（round-4 曾需把任务时间回拨成 UTC 字面量才触发，
        // 本用例钉死该反模式不得回归）。
        var holder = new java.util.concurrent.atomic.AtomicReference<
                com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper<AssistantTask>>();
        when(taskMapper.selectList(any())).thenAnswer(inv -> {
            holder.set(inv.getArgument(0));
            return List.of();
        });

        publisher.compensateUnpublishedAnswers();

        var seg = holder.get().getSqlSegment();
        assertTrue(seg.contains("updated_at < NOW(3)"),
                "阈值须由 DB 时钟计算（NOW(3)），不得用 JVM 时刻: " + seg);
        assertTrue(seg.contains("INTERVAL 60 SECOND"),
                "60s 阈值间隔须在 SQL 内: " + seg);
    }

    @Test
    void publish_grantQueryConstrainsGroupPublicInWhere() throws Exception {
        // round-4：GROUP_PUBLIC 约束必须在授权查询条件内——同群 PERSONAL 与
        // GROUP_PUBLIC 并存时，无类型约束的 LIMIT 1 可能误选 PERSONAL，把正常
        // 回复永久记为 SKIPPED（权限拒绝≠授权误选）。
        // mock 无法体现 SQL 条件，用 thenAnswer 检查 publisher 实际构造的 wrapper。
        var grantMapper = mock(com.xzll.business.mapper.AssistantIndexGrantMapper.class);
        var holder = new java.util.concurrent.atomic.AtomicReference<
                com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper<com.xzll.business.entity.mysql.AssistantIndexGrant>>();
        when(grantMapper.selectOne(any())).thenAnswer(inv -> {
            holder.set(inv.getArgument(0));
            var g = new com.xzll.business.entity.mysql.AssistantIndexGrant();
            g.setGrantType(com.xzll.business.entity.mysql.AssistantIndexGrant.TYPE_GROUP_PUBLIC);
            g.setChatId("100-2-9527");
            g.setStatus("ACTIVE");
            g.setVisibleFromMs(0L);
            return g;
        });
        ReflectionTestUtils.setField(publisher, "grantMapper", grantMapper);

        AssistantTask task = groupPublicTask(null, null, AssistantTask.STATUS_SUCCEEDED,
                MAPPER.writeValueAsString(Map.of("answer", "回答", "citations", List.of())));
        when(taskMapper.update(isNull(), any(LambdaUpdateWrapper.class))).thenReturn(1, 1);

        publisher.publishGroupAnswer(task);

        var w = holder.get();
        assertNotNull(w, "publisher 必须以授权查询发起 selectOne");
        // 注：本 MyBatis-Plus 版本 getParamNameValuePairs 在条件生成后被回收，
        // 条件存在性以 sqlSegment 为准（round-4 探针实证）
        var seg = w.getSqlSegment();
        assertTrue(seg.contains("chat_id"), "查询须限定本会话 chatId: " + seg);
        assertTrue(seg.contains("status"), "查询须限定 ACTIVE: " + seg);
        assertTrue(seg.contains("grant_type"), "查询须在条件内限定 grant_type"
                + "（GROUP_PUBLIC，防误选个人授权）: " + seg);
        verify(mq).sendClusterEvent(anyString(), any(), eq("100-2-9527"));
    }

    @Test
    void publish_onlyPersonalActive_stillSkips_butAsAuthorizationMismatch() throws Exception {
        // 只有 PERSONAL 授权（查询限定 GROUP_PUBLIC 后查不到）：仍不发布，但语义是
        // "无公开授权"而非误选——该场景不应因查询顺序而偶发
        var grantMapper = mock(com.xzll.business.mapper.AssistantIndexGrantMapper.class);
        when(grantMapper.selectOne(any())).thenReturn(null);
        ReflectionTestUtils.setField(publisher, "grantMapper", grantMapper);

        AssistantTask task = groupPublicTask(null, null, AssistantTask.STATUS_SUCCEEDED,
                MAPPER.writeValueAsString(Map.of("answer", "回答", "citations", List.of())));
        publisher.publishGroupAnswer(task);
        verify(mq, never()).sendClusterEvent(anyString(), any(), anyString());
    }

    // ==================== E-UX：群内回复人话化（2026-10-07） ====================

    @Test
    void buildAnswer_prefersDisplayVersion_andHumanizesCitations() throws Exception {
        String resultJson = MAPPER.writeValueAsString(Map.of(
                "answer", "预算 120 [msg:7001]",
                "answer_display", "预算 120（10月3日 小周）",
                "citations", List.of(Map.of(
                        "msgId", "7001", "msgCreateTime", 1790992800000L,
                        "fromNickname", "小周", "summary", "人均预算120"))));
        String text = ReflectionTestUtils.invokeMethod(publisher, "buildAnswerText",
                MAPPER.readTree(resultJson));
        assertNotNull(text);
        assertTrue(text.startsWith("预算 120（10月3日 小周）"),
                "优先展示版正文（人话化行内引用）: " + text);
        assertTrue(text.contains("10月3日 小周「人均预算120」"),
                "尾部依据为人话（日期+昵称+摘要）: " + text);
        assertFalse(text.contains("[msg:7001]"), "不再直出裸 msgId: " + text);
    }

    @Test
    void buildAnswer_legacyResultWithoutDisplay_fallsBackToMsgIdForm() throws Exception {
        // 旧任务无人话素材：回退 answer 原文 + [msg:ID] 依据（兼容，不空转）
        String resultJson = MAPPER.writeValueAsString(Map.of(
                "answer", "旧回答",
                "citations", List.of(Map.of("msgId", "7002"))));
        String text = ReflectionTestUtils.invokeMethod(publisher, "buildAnswerText",
                MAPPER.readTree(resultJson));
        assertEquals("旧回答\n\n依据： [msg:7002]", text);
    }

    @Test
    void plainChatText_stripsMarkdownKeepLines() {
        String in = "## 总结\n- **保险**：已买\n- 装备：登山鞋\n代码 `x` 结束";
        String out = AssistantGroupAnswerPublisher.plainChatText(in);
        assertFalse(out.contains("##"));
        assertFalse(out.contains("**"));
        assertFalse(out.contains("`"));
        assertTrue(out.contains("· 保险：已买"), "行首列表符转中点: " + out);
        assertTrue(out.contains("总结"), "标题文字保留");
        assertTrue(out.contains("\n"), "换行保留");
    }
}
