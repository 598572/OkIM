package com.xzll.business.service.impl;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.xzll.business.config.nacos.AssistantAiConfig;
import com.xzll.business.dto.request.AssistantTaskCreateDTO;
import com.xzll.business.dto.response.AssistantTaskVO;
import com.xzll.business.entity.mysql.AssistantTask;
import com.xzll.business.mapper.AssistantTaskMapper;
import com.xzll.business.service.AiServiceClient;
import com.xzll.business.service.AssistantMessageReader;
import com.xzll.business.service.AssistantSseHub;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.util.msgId.SnowflakeIdService;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.test.util.ReflectionTestUtils;

import java.time.LocalDateTime;
import java.util.Map;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.contains;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.timeout;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 助手任务服务单元测试（A 批）。
 *
 * 覆盖：身份与范围校验、幂等复用、派发成功/退避/达上限、回调幂等落库、
 * 取消归属校验、挂起任务向 Python 补查。
 */
class AssistantTaskServiceImplTest {

    private AssistantTaskServiceImpl service;
    private AssistantTaskMapper taskMapper;
    private AssistantMessageReader messageReader;
    private AiServiceClient aiServiceClient;
    private AssistantSseHub sseHub;
    private SnowflakeIdService snowflakeIdService;
    private AssistantAiConfig aiConfig;
    private com.xzll.business.service.AssistantGroupAnswerPublisher groupAnswerPublisher;

    private static final ObjectMapper MAPPER = new ObjectMapper();

    /** 无 Spring 容器的单测需要手动注册表信息，否则 LambdaWrapper 抛 can not find lambda cache */
    @BeforeAll
    static void initTableInfo() {
        com.baomidou.mybatisplus.core.metadata.TableInfoHelper.initTableInfo(
                new org.apache.ibatis.builder.MapperBuilderAssistant(
                        new com.baomidou.mybatisplus.core.MybatisConfiguration(), ""),
                AssistantTask.class);
    }

    @BeforeEach
    void setUp() {
        service = new AssistantTaskServiceImpl();
        taskMapper = mock(AssistantTaskMapper.class);
        messageReader = mock(AssistantMessageReader.class);
        aiServiceClient = mock(AiServiceClient.class);
        sseHub = mock(AssistantSseHub.class);
        groupAnswerPublisher = mock(com.xzll.business.service.AssistantGroupAnswerPublisher.class);
        snowflakeIdService = mock(SnowflakeIdService.class);
        aiConfig = new AssistantAiConfig();

        ReflectionTestUtils.setField(service, "taskMapper", taskMapper);
        ReflectionTestUtils.setField(service, "messageReader", messageReader);
        ReflectionTestUtils.setField(service, "aiServiceClient", aiServiceClient);
        ReflectionTestUtils.setField(service, "sseHub", sseHub);
        ReflectionTestUtils.setField(service, "snowflakeIdService", snowflakeIdService);
        ReflectionTestUtils.setField(service, "aiConfig", aiConfig);
        ReflectionTestUtils.setField(service, "groupAnswerPublisher", groupAnswerPublisher);
        when(snowflakeIdService.generateSimpleMessageId()).thenReturn("12345678901");
    }

    private AssistantTaskCreateDTO dto() {
        AssistantTaskCreateDTO dto = new AssistantTaskCreateDTO();
        dto.setClientRequestId("cr-1");
        dto.setChatId("100-2-9");
        dto.setTaskType("SUMMARY");
        dto.setRangeStartMs(1000L);
        dto.setRangeEndMs(2000L);
        return dto;
    }

    /** F01（round-3）公共脚手架：QUESTION 任务创建链路 mock。 */
    private void mockQuestionCreateChain() {
        when(messageReader.userCanAccessChat("100", "100-2-9")).thenReturn(true);
        when(messageReader.isGroupChat("100-2-9")).thenReturn(true);
        when(messageReader.latestMessageRef("100-2-9", true)).thenReturn(new long[]{1500L, 42L});
        when(taskMapper.selectOne(any())).thenReturn(null);
        when(taskMapper.insert(any(AssistantTask.class))).thenReturn(1);
    }

    /** 构造已成功的旧问答任务（同用户同会话），answer/citations 为服务端存储结果。 */
    private AssistantTask priorTask(long id, String userId, String chatId,
                                    String answer, List<String> citations) throws Exception {
        AssistantTask prior = new AssistantTask();
        prior.setId(id);
        prior.setUserId(userId);
        prior.setChatId(chatId);
        prior.setTaskType("QUESTION");
        prior.setStatus(AssistantTask.STATUS_SUCCEEDED);
        prior.setResultJson(MAPPER.writeValueAsString(Map.of(
                "answer", answer,
                "citations", citations.stream()
                        .map(c -> Map.<String, Object>of("msgId", c)).toList())));
        return prior;
    }

    /** F01（round-3）：assistant 历史回答绑定可信旧任务——正常连续追问保留，正文以服务端存储为准。 */
    @Test
    void createTask_sanitizeHistory_keepsTrustedPriorAnswer() throws Exception {
        mockQuestionCreateChain();
        when(taskMapper.selectById(111L)).thenReturn(
                priorTask(111L, "100", "100-2-9", "服务端存储的回答", List.of("out-ok")));
        when(messageReader.readByMsgIds(any(AssistantTask.class), any()))
                .thenAnswer(inv -> List.of(Map.<String, Object>of("msgId", "out-ok", "msgCreateTime", 1)));

        AssistantTaskCreateDTO d = dto();
        d.setTaskType("QUESTION");
        d.setQuestion("追问");
        d.setHistory(List.of(
                Map.<String, Object>of("role", "user", "content", "问"),
                Map.<String, Object>of("role", "assistant", "content", "客户端伪造文本",
                        "citations", List.of("out-ok"), "taskId", "111")));
        ArgumentCaptor<AssistantTask> captor = ArgumentCaptor.forClass(AssistantTask.class);
        assertEquals(1, service.createTask("100", d).getCode());
        verify(taskMapper).insert(captor.capture());
        String historyJson = captor.getValue().getHistoryJson();
        assertNotNull(historyJson);
        assertTrue(historyJson.contains("服务端存储的回答"), "正文以服务端存储结果重建");
        assertFalse(historyJson.contains("客户端伪造文本"), "客户端文本不作为依据");
        assertTrue(historyJson.contains("out-ok"));
    }

    /** F01：只凭一个当前可见但无关的 citation 不能保留任意旧回答（无 taskId/未知 taskId 剔除）。 */
    @Test
    void createTask_sanitizeHistory_dropsUnboundAssistantEntries() throws Exception {
        mockQuestionCreateChain();
        when(messageReader.readByMsgIds(any(AssistantTask.class), any()))
                .thenAnswer(inv -> {
                    List<?> ids = inv.getArgument(1);
                    return ids.contains("out-ok")
                            ? List.of(Map.<String, Object>of("msgId", "out-ok", "msgCreateTime", 1))
                            : List.of();
                });

        AssistantTaskCreateDTO d = dto();
        d.setTaskType("QUESTION");
        d.setQuestion("追问");
        d.setHistory(List.of(
                Map.<String, Object>of("role", "assistant", "content", "无 taskId 的旧回答",
                        "citations", List.of("out-ok")),
                Map.<String, Object>of("role", "assistant", "content", "未知 taskId",
                        "citations", List.of("out-ok"), "taskId", "999")));
        assertEquals(1, service.createTask("100", d).getCode());
        ArgumentCaptor<AssistantTask> captor = ArgumentCaptor.forClass(AssistantTask.class);
        verify(taskMapper).insert(captor.capture());
        assertNull(captor.getValue().getHistoryJson(), "无可信绑定的 assistant 条目全部剔除");
    }

    /** F01：跨会话/他人旧任务拒绝绑定。 */
    @Test
    void createTask_sanitizeHistory_rejectsCrossChatAndForeignPriorTasks() throws Exception {
        mockQuestionCreateChain();
        when(taskMapper.selectById(222L)).thenReturn(
                priorTask(222L, "100", "100-2-OTHER", "跨会话回答", List.of("x")));
        when(taskMapper.selectById(333L)).thenReturn(
                priorTask(333L, "200", "100-2-9", "他人任务回答", List.of("x")));

        AssistantTaskCreateDTO d = dto();
        d.setTaskType("QUESTION");
        d.setQuestion("追问");
        d.setHistory(List.of(
                Map.<String, Object>of("role", "assistant", "content", "跨会话",
                        "citations", List.of("x"), "taskId", "222"),
                Map.<String, Object>of("role", "assistant", "content", "他人任务",
                        "citations", List.of("x"), "taskId", "333")));
        assertEquals(1, service.createTask("100", d).getCode());
        ArgumentCaptor<AssistantTask> captor = ArgumentCaptor.forClass(AssistantTask.class);
        verify(taskMapper).insert(captor.capture());
        assertNull(captor.getValue().getHistoryJson());
    }

    /** F01：绑定可信旧任务后引用失效（撤回/清空/权限变化）→ 整条剔除；user 条目原样透传。 */
    @Test
    void createTask_sanitizeHistory_dropsStaleAnswers() throws Exception {
        mockQuestionCreateChain();
        when(taskMapper.selectById(111L)).thenReturn(
                priorTask(111L, "100", "100-2-9", "失效回答", List.of("out-stale")));
        // 边界核验：out-stale 已撤回/清空/越界，out-ok 仍可见
        when(messageReader.readByMsgIds(any(AssistantTask.class), any()))
                .thenAnswer(inv -> {
                    List<?> ids = inv.getArgument(1);
                    return ids.contains("out-ok")
                            ? List.of(Map.<String, Object>of("msgId", "out-ok", "msgCreateTime", 1))
                            : List.of();
                });

        AssistantTaskCreateDTO d = dto();
        d.setTaskType("QUESTION");
        d.setQuestion("追问");
        d.setHistory(List.of(
                Map.<String, Object>of("role", "user", "content", "用户输入原样透传"),
                Map.<String, Object>of("role", "assistant", "content", "旧文本",
                        "citations", List.of("out-stale"), "taskId", "111")));
        ArgumentCaptor<AssistantTask> captor = ArgumentCaptor.forClass(AssistantTask.class);
        assertEquals(1, service.createTask("100", d).getCode());
        verify(taskMapper).insert(captor.capture());
        String historyJson = captor.getValue().getHistoryJson();
        assertNotNull(historyJson);
        assertTrue(historyJson.contains("用户输入原样透传"), "普通用户输入与生成回答信任级不同，原样透传");
        assertFalse(historyJson.contains("失效回答"), "引用失效的可信旧回答也必须剔除");
    }

    private AssistantTask savedTask(String status, String dispatchStatus) {
        AssistantTask task = new AssistantTask();
        task.setId(12345678901L);
        task.setClientRequestId("cr-1");
        task.setUserId("100");
        task.setChatId("100-2-9");
        task.setChatType(AssistantTask.CHAT_TYPE_GROUP);
        task.setTaskType("SUMMARY");
        task.setRangeStartMs(1000L);
        task.setRangeEndMs(2000L);
        task.setStatus(status);
        task.setGeneration(0);
        task.setDispatchStatus(dispatchStatus);
        task.setDispatchAttempts(0);
        return task;
    }

    // ------------------------------------------------------------ 创建

    @Test
    void createTask_requiresLogin() {
        assertTrue(service.createTask(null, dto()).getCode() != 1);
    }

    @Test
    void createTask_rejectsUnsupportedType() {
        AssistantTaskCreateDTO d = dto();
        d.setTaskType("TRANSLATE");
        assertTrue(service.createTask("100", d).getCode() != 1);
    }

    /** C 批：待办提取走通用创建入口（Flutter extractTodos 调 taskType=EXTRACT_TODOS） */
    @Test
    void createTask_acceptsExtractTodos() {
        when(messageReader.userCanAccessChat("100", "100-2-9")).thenReturn(true);
        when(messageReader.isGroupChat("100-2-9")).thenReturn(true);
        when(messageReader.latestMessageRef("100-2-9", true)).thenReturn(new long[]{1500L, 42L});
        when(taskMapper.selectOne(any())).thenReturn(null);
        when(taskMapper.insert(any(AssistantTask.class))).thenReturn(1);

        AssistantTaskCreateDTO d = dto();
        d.setTaskType("EXTRACT_TODOS");
        WebBaseResponse<AssistantTaskVO> resp = service.createTask("100", d);

        assertEquals(1, resp.getCode());
        ArgumentCaptor<AssistantTask> captor = ArgumentCaptor.forClass(AssistantTask.class);
        verify(taskMapper).insert(captor.capture());
        assertEquals("EXTRACT_TODOS", captor.getValue().getTaskType());
    }

    @Test
    void createTask_rejectsInvalidRange() {
        AssistantTaskCreateDTO d = dto();
        d.setRangeEndMs(1000L);
        d.setRangeStartMs(2000L);
        assertTrue(service.createTask("100", d).getCode() != 1);
    }

    @Test
    void createTask_rejectsOversizedRange() {
        AssistantTaskCreateDTO d = dto();
        d.setRangeEndMs(d.getRangeStartMs() + 32L * 24 * 3600 * 1000);
        assertTrue(service.createTask("100", d).getCode() != 1);
    }

    /** B 批：问答 rangeStart=0 表达"不限起点"（取数边界由授权+任务上界控制），豁免跨度护栏 */
    @Test
    void createTask_questionAllowsFullHistoryRange() {
        when(messageReader.userCanAccessChat("100", "100-2-9")).thenReturn(true);
        when(messageReader.isGroupChat("100-2-9")).thenReturn(true);
        when(messageReader.latestMessageRef("100-2-9", true)).thenReturn(new long[]{1500L, 42L});
        when(taskMapper.selectOne(any())).thenReturn(null);
        when(taskMapper.insert(any(AssistantTask.class))).thenReturn(1);

        AssistantTaskCreateDTO d = dto();
        d.setTaskType("QUESTION");
        d.setQuestion("我们聊过什么");
        d.setRangeStartMs(0L);
        d.setRangeEndMs(System.currentTimeMillis() + 24 * 3600 * 1000L);
        WebBaseResponse<AssistantTaskVO> resp = service.createTask("100", d);
        assertEquals(1, resp.getCode(), "QUESTION 不应被跨度护栏拒绝（App 契约：问答不按范围截断）");
    }

    @Test
    void createTask_rejectsUnauthorizedChat() {
        when(messageReader.userCanAccessChat("100", "100-2-9")).thenReturn(false);
        assertTrue(service.createTask("100", dto()).getCode() != 1);
        verify(taskMapper, never()).insert(any(AssistantTask.class));
    }

    @Test
    void createTask_idempotentByClientRequestId() {
        when(messageReader.userCanAccessChat("100", "100-2-9")).thenReturn(true);
        when(messageReader.isGroupChat("100-2-9")).thenReturn(true);
        when(taskMapper.selectOne(any())).thenReturn(savedTask("RUNNING", "DISPATCHED"));
        WebBaseResponse<AssistantTaskVO> resp = service.createTask("100", dto());
        assertEquals(1, resp.getCode());
        assertEquals("12345678901", resp.getData().getTaskId());
        verify(taskMapper, never()).insert(any(AssistantTask.class));
    }

    @Test
    void createTask_persistsPendingTaskAndReturnsVo() {
        when(messageReader.userCanAccessChat("100", "100-2-9")).thenReturn(true);
        when(messageReader.isGroupChat("100-2-9")).thenReturn(true);
        when(messageReader.latestMessageRef("100-2-9", true)).thenReturn(new long[]{1500L, 42L});
        when(taskMapper.selectOne(any())).thenReturn(null);
        when(taskMapper.insert(any(AssistantTask.class))).thenReturn(1);

        WebBaseResponse<AssistantTaskVO> resp = service.createTask("100", dto());

        assertEquals(1, resp.getCode());
        ArgumentCaptor<AssistantTask> captor = ArgumentCaptor.forClass(AssistantTask.class);
        verify(taskMapper).insert(captor.capture());
        AssistantTask inserted = captor.getValue();
        assertEquals(AssistantTask.STATUS_ACCEPTED, inserted.getStatus());
        assertEquals(AssistantTask.DISPATCH_PENDING, inserted.getDispatchStatus());
        assertEquals(Long.valueOf(1500L), inserted.getUpperBoundTimeMs());
        assertEquals("42", inserted.getUpperBoundMsgId());
        assertEquals("GROUP", inserted.getChatType());
        assertNotNull(resp.getData().getTaskId());
    }

    // ------------------------------------------------------------ 派发与补偿

    @Test
    void dispatch_successMarksRunning() throws Exception {
        AssistantTask task = savedTask("ACCEPTED", "PENDING");
        when(taskMapper.selectList(any())).thenReturn(List.of(task));
        when(taskMapper.selectById(12345678901L)).thenReturn(task);
        when(aiServiceClient.submitJob(anyString())).thenReturn(
                new AiServiceClient.AiResponse(202, MAPPER.readTree("{\"generation\":0}")));

        service.dispatchPendingTasks();

        verify(aiServiceClient).submitJob(contains("12345678901"));
        ArgumentCaptor<com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper> captor =
                ArgumentCaptor.forClass(com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper.class);
        verify(taskMapper).update(isNull(), captor.capture());
        var params = captor.getValue().getParamNameValuePairs().values();
        assertTrue(params.contains(AssistantTask.STATUS_RUNNING));
        assertTrue(params.contains(AssistantTask.DISPATCH_DISPATCHED));
    }

    @Test
    void dispatch_httpFailureBacksOff() {
        AssistantTask task = savedTask("ACCEPTED", "PENDING");
        when(taskMapper.selectList(any())).thenReturn(List.of(task));
        when(taskMapper.selectById(12345678901L)).thenReturn(task);
        try {
            when(aiServiceClient.submitJob(anyString()))
                    .thenThrow(new RuntimeException("connect refused"));
        } catch (Exception ignored) {
        }

        service.dispatchPendingTasks();

        ArgumentCaptor<com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper> captor =
                ArgumentCaptor.forClass(com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper.class);
        verify(taskMapper).update(isNull(), captor.capture());
        assertTrue(captor.getValue().getParamNameValuePairs().values().contains(1),
                "派发尝试次数应记为 1");
    }

    @Test
    void dispatch_maxAttemptsMarksFailed() {
        AssistantTask task = savedTask("ACCEPTED", "PENDING");
        task.setDispatchAttempts(aiConfig.getDispatchMaxAttempts());
        when(taskMapper.selectList(any())).thenReturn(List.of(task));
        when(taskMapper.selectById(12345678901L)).thenReturn(task);
        try {
            when(aiServiceClient.submitJob(anyString()))
                    .thenThrow(new RuntimeException("connect refused"));
        } catch (Exception ignored) {
        }

        service.dispatchPendingTasks();

        ArgumentCaptor<com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper> captor =
                ArgumentCaptor.forClass(com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper.class);
        verify(taskMapper).update(isNull(), captor.capture());
        assertTrue(captor.getValue().getParamNameValuePairs().values()
                .contains(AssistantTask.STATUS_FAILED));
        assertTrue(captor.getValue().getParamNameValuePairs().values()
                .contains(AssistantTask.DISPATCH_FAILED));
    }

    @Test
    void dispatch_skipsAlreadyDispatched() throws Exception {
        AssistantTask task = savedTask("RUNNING", "DISPATCHED");
        when(taskMapper.selectById(12345678901L)).thenReturn(task);
        when(taskMapper.selectList(any())).thenReturn(List.of(task));

        service.dispatchPendingTasks();

        verify(aiServiceClient, never()).submitJob(anyString());
    }

    // ------------------------------------------------------------ 回调

    @Test
    void callback_successStoresResult() throws Exception {
        AssistantTask task = savedTask("RUNNING", "DISPATCHED");
        when(taskMapper.selectById(12345678901L)).thenReturn(task);
        when(taskMapper.update(any(), any())).thenReturn(1);
        String body = "{\"status\":\"SUCCEEDED\",\"generation\":1,"
                + "\"result\":{\"summary\":\"结论\"},\"usage\":{\"total_tokens\":10},"
                + "\"modelName\":\"glm-4.7\"}";

        WebBaseResponse<Boolean> resp = service.handleCallback("12345678901",
                MAPPER.readTree(body));

        assertEquals(1, resp.getCode());
        verify(sseHub).completeTask("12345678901", AssistantTask.STATUS_SUCCEEDED, 1);
    }

    @Test
    void callback_duplicateAfterTerminalIsIdempotent() throws Exception {
        AssistantTask task = savedTask("SUCCEEDED", "DISPATCHED");
        when(taskMapper.selectById(12345678901L)).thenReturn(task);
        String body = "{\"status\":\"SUCCEEDED\",\"generation\":1,\"result\":{}}";

        assertEquals(1, service.handleCallback("12345678901", MAPPER.readTree(body)).getCode());
        verify(taskMapper, never()).update(any(), any());
    }

    @Test
    void callback_invalidStatusRejected() throws Exception {
        AssistantTask task = savedTask("RUNNING", "DISPATCHED");
        when(taskMapper.selectById(12345678901L)).thenReturn(task);

        assertTrue(service.handleCallback("12345678901",
                MAPPER.readTree("{\"status\":\"WEIRD\"}")).getCode() != 1);
    }

    @Test
    void callback_missingTaskRejected() throws Exception {
        when(taskMapper.selectById(999L)).thenReturn(null);
        assertTrue(service.handleCallback("999", MAPPER.readTree("{\"status\":\"SUCCEEDED\"}"))
                .getCode() != 1);
    }

    // ------------------------------------------------------------ 取消

    @Test
    void cancelTask_ownerOnly() {
        AssistantTask task = savedTask("RUNNING", "DISPATCHED");
        task.setUserId("200");
        when(taskMapper.selectById(12345678901L)).thenReturn(task);

        assertTrue(service.cancelTask("100", "12345678901").getCode() != 1);
    }

    @Test
    void cancelTask_notifiesPythonAndClosesSse() throws Exception {
        AssistantTask task = savedTask("RUNNING", "DISPATCHED");
        when(taskMapper.selectById(12345678901L)).thenReturn(task);
        when(taskMapper.update(any(), any())).thenReturn(1);
        when(aiServiceClient.cancelJob(anyString())).thenReturn(
                new AiServiceClient.AiResponse(200, MAPPER.readTree("{\"cancelled\":true}")));

        WebBaseResponse<AssistantTaskVO> resp = service.cancelTask("100", "12345678901");

        assertEquals(1, resp.getCode());
        verify(aiServiceClient, timeout(2000)).cancelJob("12345678901");
        verify(sseHub).completeTask(eq("12345678901"), eq(AssistantTask.STATUS_CANCELLED), anyInt());
    }

    // ------------------------------------------------------------ 挂起补查

    @Test
    void recoverStuckTasks_mirrorsTerminalFromPython() throws Exception {
        AssistantTask task = savedTask("RUNNING", "DISPATCHED");
        task.setUpdatedAt(LocalDateTime.now().minusMinutes(10));
        when(taskMapper.selectList(any())).thenReturn(List.of(task));
        when(aiServiceClient.jobStatus("12345678901")).thenReturn(
                new AiServiceClient.AiResponse(200, MAPPER.readTree(
                        "{\"status\":\"SUCCEEDED\",\"generation\":1,\"result\":{\"summary\":\"s\"}}")));
        when(taskMapper.selectById(12345678901L)).thenReturn(
                savedTask("RUNNING", "DISPATCHED"));
        when(taskMapper.update(any(), any())).thenReturn(1);

        service.recoverStuckTasks();

        verify(sseHub).completeTask("12345678901", AssistantTask.STATUS_SUCCEEDED, 1);
    }

    @Test
    void recoverStuckTasks_ignoresStillRunning() throws Exception {
        AssistantTask task = savedTask("RUNNING", "DISPATCHED");
        task.setUpdatedAt(LocalDateTime.now().minusMinutes(10));
        when(taskMapper.selectList(any())).thenReturn(List.of(task));
        when(aiServiceClient.jobStatus("12345678901")).thenReturn(
                new AiServiceClient.AiResponse(200, MAPPER.readTree("{\"status\":\"RUNNING\"}")));

        service.recoverStuckTasks();

        verify(sseHub, never()).completeTask(anyString(), anyString(), anyInt());
    }

    /** R3 注入点 A：发布触发失败不得回滚 SUCCEEDED 落库——publishStatus 留空由补偿恢复。 */
    @Test
    void callback_publishTriggerFails_taskStillSucceeded() throws Exception {
        AssistantTask task = savedTask("RUNNING", "DISPATCHED");
        task.setMode("GROUP_PUBLIC");
        when(taskMapper.selectById(12345678901L)).thenReturn(task);
        when(taskMapper.update(any(), any())).thenReturn(1);
        doThrow(new RuntimeException("崩溃注入：结果已保存、意图未建"))
                .when(groupAnswerPublisher).publishGroupAnswer(any());

        WebBaseResponse<Boolean> resp = service.handleCallback("12345678901",
                MAPPER.readTree("{\"status\":\"SUCCEEDED\",\"generation\":1,"
                        + "\"result\":{\"answer\":\"答\"},\"citations\":[]}"));

        assertEquals(1, resp.getCode(), "落库不得因发布异常回滚");
        ArgumentCaptor<AssistantTask> captor = ArgumentCaptor.forClass(AssistantTask.class);
        verify(groupAnswerPublisher).publishGroupAnswer(captor.capture());
        assertNotNull(captor.getValue().getResultJson(), "补偿所需 resultJson 已同步");
        // 此时任务 publishStatus 为空 → AssistantGroupAnswerPublisherTest 的 NULL 窗口补偿覆盖
    }

    /** D 批实录：群公开任务回调后发布，publisher 收到的 task 必须带 resultJson
     *  （此前传的是更新前的旧对象，resultJson=null → 读取"内容为空"跳过发布）。 */
    @Test
    void callback_groupPublicTaskPublishesWithResult() throws Exception {
        AssistantTask task = savedTask("RUNNING", "DISPATCHED");
        task.setMode("GROUP_PUBLIC");
        when(taskMapper.selectById(12345678901L)).thenReturn(task);
        when(taskMapper.update(any(), any())).thenReturn(1);
        String body = "{\"status\":\"SUCCEEDED\",\"generation\":1,"
                + "\"result\":{\"answer\":\"机器人回答\",\"citations\":[]},\"modelName\":\"glm\"}";

        service.handleCallback("12345678901", MAPPER.readTree(body));

        org.mockito.ArgumentCaptor<AssistantTask> captor =
                org.mockito.ArgumentCaptor.forClass(AssistantTask.class);
        verify(groupAnswerPublisher).publishGroupAnswer(captor.capture());
        AssistantTask published = captor.getValue();
        assertTrue(published.getResultJson() != null
                        && published.getResultJson().contains("机器人回答"),
                "publish 收到的 task.resultJson 必须已含回答（否则读取为空跳过发布）");
    }

    @Test
    void recoverStuck_thresholdUsesDbClock_notJvmLiteral() {
        // R0-1：卡死恢复与发布补偿同一偏差——updated_at 是 DB 会话时区字面量，
        // 阈值不得来自 JVM/容器时钟（132 容器 UTC 时会晚 8 小时命中）。
        var holder = new java.util.concurrent.atomic.AtomicReference<
                com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper<AssistantTask>>();
        when(taskMapper.selectList(any())).thenAnswer(inv -> {
            holder.set(inv.getArgument(0));
            return List.of();
        });

        service.recoverStuckTasks();

        var seg = holder.get().getSqlSegment();
        assertTrue(seg.contains("updated_at < NOW(3)"),
                "阈值须由 DB 时钟计算（NOW(3)），不得用 JVM 时刻: " + seg);
        assertTrue(seg.contains("INTERVAL"), "卡死阈值间隔须在 SQL 内: " + seg);
    }
}
