package com.xzll.business.service.impl;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.xzll.business.entity.mysql.AssistantTask;
import com.xzll.business.entity.mysql.AssistantTodo;
import com.xzll.business.mapper.AssistantTaskMapper;
import com.xzll.business.mapper.AssistantTodoMapper;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.util.msgId.SnowflakeIdService;
import com.mongodb.BasicDBObject;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Query;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;

/**
 * R2 返工：待办确认必须核实真实候选。
 *
 * 覆盖：任务类型/成功状态校验、draftId 真实存在（伪造拒绝）、来源字段以服务端为准、
 * 来源撤回拒绝、幂等重复、顺序冲突与并发唯一键冲突行为一致、正常保存。
 */
class AssistantTodoServiceImplTest {

    private static final long TASK_ID = 12345678901L;
    private static final ObjectMapper MAPPER = new ObjectMapper();

    private AssistantTodoServiceImpl service;
    private AssistantTodoMapper todoMapper;
    private AssistantTaskMapper taskMapper;
    private MongoTemplate mongoTemplate;
    private com.xzll.business.service.AssistantMessageReader messageReader;

    @BeforeEach
    void setUp() {
        service = new AssistantTodoServiceImpl();
        todoMapper = mock(AssistantTodoMapper.class);
        taskMapper = mock(AssistantTaskMapper.class);
        mongoTemplate = mock(MongoTemplate.class);
        SnowflakeIdService snowflakeIdService = mock(SnowflakeIdService.class);
        when(snowflakeIdService.generateSimpleMessageId()).thenReturn("98765432101");
        ReflectionTestUtils.setField(service, "todoMapper", todoMapper);
        ReflectionTestUtils.setField(service, "taskMapper", taskMapper);
        ReflectionTestUtils.setField(service, "mongoTemplate", mongoTemplate);
        messageReader = mock(com.xzll.business.service.AssistantMessageReader.class);
        ReflectionTestUtils.setField(service, "messageReader", messageReader);
        when(messageReader.userCanAccessChat("100", "100-2-9527")).thenReturn(true);
        // 默认：来源消息按任务边界核验可见
        when(messageReader.readByMsgIds(any(AssistantTask.class), any()))
                .thenAnswer(inv -> List.of(Map.of("msgId", ((List<?>) inv.getArgument(1)).get(0),
                        "msgCreateTime", 1, "msgContent", "原文")));
        ReflectionTestUtils.setField(service, "snowflakeIdService", snowflakeIdService);
        when(todoMapper.insert(any(AssistantTodo.class))).thenReturn(1);
        // 默认：来源消息未撤回
        when(mongoTemplate.count(any(Query.class), eq(com.xzll.business.entity.mongo.ImGroupMsgRecordMongo.class)))
                .thenReturn(1L);
        when(mongoTemplate.count(any(Query.class), eq(com.xzll.business.entity.mongo.ImC2CMsgRecordMongo.class)))
                .thenReturn(1L);
    }

    private AssistantTask succeededExtractTask() throws Exception {
        AssistantTask task = new AssistantTask();
        task.setId(TASK_ID);
        task.setUserId("100");
        task.setChatId("100-2-9527");
        task.setTaskType("EXTRACT_TODOS");
        task.setStatus(AssistantTask.STATUS_SUCCEEDED);
        task.setResultJson(MAPPER.writeValueAsString(Map.of(
                "drafts", List.of(Map.of(
                        "draft_id", "d-1",
                        "item", "订门票",
                        "evidence_msg_id", "7001",
                        "owner_evidence", "小王")))));
        return task;
    }

    private Map<String, Object> body(String draftId, String item, String evidenceMsgId) {
        return Map.of("taskId", String.valueOf(TASK_ID), "draftId", draftId,
                "item", item, "evidenceMsgId", evidenceMsgId == null ? "" : evidenceMsgId);
    }

    private WebBaseResponse<Object> confirm(Map<String, Object> body) {
        return service.confirm("100", MAPPER.valueToTree(body));
    }

    // ------------------------------------------------------------ 校验链

    @Test
    void confirm_rejectsNonExtractTask() throws Exception {
        AssistantTask task = succeededExtractTask();
        task.setTaskType("SUMMARY");
        when(taskMapper.selectById(TASK_ID)).thenReturn(task);
        assertNotEquals(1, confirm(body("d-1", "订门票", "7001")).getCode(),
                "非 EXTRACT_TODOS 任务不得挂待办");
        verify(todoMapper, never()).insert(any());
    }

    @Test
    void confirm_rejectsUnfinishedTask() throws Exception {
        AssistantTask task = succeededExtractTask();
        task.setStatus(AssistantTask.STATUS_RUNNING);
        when(taskMapper.selectById(TASK_ID)).thenReturn(task);
        assertNotEquals(1, confirm(body("d-1", "订门票", "7001")).getCode(),
                "未成功任务不得挂待办");
        verify(todoMapper, never()).insert(any());
    }

    @Test
    void confirm_rejectsForgedDraftId() throws Exception {
        when(taskMapper.selectById(TASK_ID)).thenReturn(succeededExtractTask());
        assertNotEquals(1, confirm(body("forged-draft", "伪造候选", "7001")).getCode(),
                "resultJson 中不存在的 draftId 必须被拒");
        verify(todoMapper, never()).insert(any());
    }

    @Test
    void confirm_usesServerSideEvidence_notClientValue() throws Exception {
        when(taskMapper.selectById(TASK_ID)).thenReturn(succeededExtractTask());
        assertEquals(1, confirm(body("d-1", "周四前买火车票", "FAKE-999")).getCode());
        ArgumentCaptor<AssistantTodo> captor = ArgumentCaptor.forClass(AssistantTodo.class);
        verify(todoMapper).insert(captor.capture());
        assertEquals("7001", captor.getValue().getEvidenceMsgId(),
                "来源字段以服务端候选为准，不采信客户端传值");
        assertEquals("小王", captor.getValue().getOwnerEvidence());
        assertEquals("周四前买火车票", captor.getValue().getItem(), "事项允许编辑");
    }

    @Test
    void confirm_rejectsWithdrawnEvidence() throws Exception {
        when(taskMapper.selectById(TASK_ID)).thenReturn(succeededExtractTask());
        // 群消息已撤回：统一边界读取返回空 → 来源不可见
        when(messageReader.readByMsgIds(any(AssistantTask.class), any()))
                .thenReturn(List.of());
        WebBaseResponse<Object> resp = confirm(body("d-1", "订门票", "7001"));
        assertNotEquals(1, resp.getCode(), "来源撤回的候选必须拒绝保存");
        assertTrue(String.valueOf(resp.getMsg()).contains("撤回") || String.valueOf(resp.getMsg()).contains("重新提取"),
                "提示重新提取，实际: " + resp.getMsg());
        verify(todoMapper, never()).insert(any());
    }

    // ------------------------------------------------------------ 幂等与冲突

    /** 与服务端实现同口径的内容 hash（item|evidence|owner|deadline）。 */
    private String hashOf(String item, String evidence, String owner, String deadline) {
        try {
            java.security.MessageDigest digest = java.security.MessageDigest.getInstance("SHA-256");
            byte[] out = digest.digest((item + "|" + evidence + "|" + owner + "|" + (deadline == null ? "" : deadline))
                    .getBytes(java.nio.charset.StandardCharsets.UTF_8));
            StringBuilder sb = new StringBuilder();
            for (byte b : out) {
                sb.append(String.format("%02x", b));
            }
            return sb.toString();
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }

    private AssistantTodo savedTodo(String contentHash) {
        AssistantTodo todo = new AssistantTodo();
        todo.setId(555L);
        todo.setUserId("100");
        todo.setTaskId(TASK_ID);
        todo.setDraftId("d-1");
        todo.setContentHash(contentHash);
        todo.setItem("订门票");
        todo.setStatus(AssistantTodo.STATUS_OPEN);
        return todo;
    }

    @Test
    void confirm_duplicateSameContentReturnsExisting() throws Exception {
        when(taskMapper.selectById(TASK_ID)).thenReturn(succeededExtractTask());
        AssistantTodo existing = savedTodo(hashOf("订门票", "7001", "小王", null));
        when(todoMapper.selectOne(any())).thenReturn(existing);
        // 传入与已存记录一致的编辑内容（来源以服务端为准：7001/小王）
        Map<String, Object> b = Map.of("taskId", String.valueOf(TASK_ID), "draftId", "d-1",
                "item", "订门票", "evidenceMsgId", "7001", "ownerEvidence", "小王");
        WebBaseResponse<Object> resp = service.confirm("100", MAPPER.valueToTree(b));
        assertEquals(1, resp.getCode());
        verify(todoMapper, never()).insert(any());
    }

    @Test
    void confirm_differentContentReturnsConflict() throws Exception {
        when(taskMapper.selectById(TASK_ID)).thenReturn(succeededExtractTask());
        AssistantTodo existing = savedTodo("hash-of-other-content");
        when(todoMapper.selectOne(any())).thenReturn(existing);
        WebBaseResponse<Object> resp = confirm(body("d-1", "改成别的", "7001"));
        assertEquals(1, resp.getCode(), "冲突也是业务成功响应");
        Map<?, ?> data = (Map<?, ?>) resp.getData();
        assertEquals(Boolean.TRUE, data.get("conflict"), "不同内容必须标 conflict");
        verify(todoMapper, never()).insert(any());
    }

    @Test
    void confirm_concurrentDuplicateKeyConflictConsistentWithSequential() throws Exception {
        when(taskMapper.selectById(TASK_ID)).thenReturn(succeededExtractTask());
        // 首查无记录（走 insert），insert 撞唯一键，回读到不同内容的已存记录
        when(todoMapper.selectOne(any())).thenReturn(null, savedTodo("hash-of-other-content"));
        when(todoMapper.insert(any(AssistantTodo.class)))
                .thenThrow(new org.springframework.dao.DuplicateKeyException("uk_task_draft"));
        WebBaseResponse<Object> resp = confirm(body("d-1", "改成别的", "7001"));
        Map<?, ?> data = (Map<?, ?>) resp.getData();
        assertEquals(Boolean.TRUE, data.get("conflict"),
                "并发唯一键冲突回读后必须与顺序提交同判（conflict），不得静默返回已存内容");
    }

    @Test
    void confirm_savesValidDraft() throws Exception {
        when(taskMapper.selectById(TASK_ID)).thenReturn(succeededExtractTask());
        when(todoMapper.selectOne(any())).thenReturn(null);
        assertEquals(1, confirm(body("d-1", "订门票", "7001")).getCode());
        verify(todoMapper).insert(any(AssistantTodo.class));
    }
    // ------------------------------------------------------------ F02 加强

    @Test
    void confirm_rejectsBlankEvidence() throws Exception {
        AssistantTask task = succeededExtractTask();
        task.setResultJson(MAPPER.writeValueAsString(Map.of(
                "drafts", List.of(Map.of("draft_id", "d-e", "item", "无来源候选",
                                         "evidence_msg_id", "")))));
        when(taskMapper.selectById(TASK_ID)).thenReturn(task);
        WebBaseResponse<Object> resp = confirm(body("d-e", "无来源候选", ""));
        assertNotEquals(1, resp.getCode(), "空来源按原契约拒绝（不得跳过校验）");
        verify(todoMapper, never()).insert(any());
    }

    @Test
    void confirm_rejectsEvidenceOutsideTaskBounds() throws Exception {
        when(taskMapper.selectById(TASK_ID)).thenReturn(succeededExtractTask());
        // 提取后清空历史/范围变化：来源在原任务边界内已不可见
        when(messageReader.readByMsgIds(any(AssistantTask.class), any()))
                .thenReturn(List.of());
        WebBaseResponse<Object> resp = confirm(body("d-1", "订门票", "7001"));
        assertNotEquals(1, resp.getCode(), "原任务边界外来源不得保存");
        assertTrue(String.valueOf(resp.getMsg()).contains("重新提取"));
        verify(todoMapper, never()).insert(any());
    }

    @Test
    void confirm_rejectsWhenUserLostAccess() throws Exception {
        when(taskMapper.selectById(TASK_ID)).thenReturn(succeededExtractTask());
        when(messageReader.userCanAccessChat("100", "100-2-9527")).thenReturn(false);
        WebBaseResponse<Object> resp = confirm(body("d-1", "订门票", "7001"));
        assertNotEquals(1, resp.getCode(), "退群后不得保存待办");
        verify(todoMapper, never()).insert(any());
    }

    // ------------------------------------------------------------ M1-c 待办状态变更/编辑

    private WebBaseResponse<Object> update(long todoId, String action, String item) {
        java.util.Map<String, Object> b = new java.util.HashMap<>();
        b.put("todoId", String.valueOf(todoId));
        b.put("action", action);
        if (item != null) {
            b.put("item", item);
        }
        return service.update("100", MAPPER.valueToTree(b));
    }

    @Test
    void update_marksDoneOnOpen() {
        AssistantTodo todo = savedTodo("hash");
        when(todoMapper.selectById(555L)).thenReturn(todo);
        assertEquals(1, update(555L, "DONE", null).getCode());
        assertEquals(AssistantTodo.STATUS_DONE, todo.getStatus());
        verify(todoMapper).updateById(todo);
    }

    @Test
    void update_doneRepeatedIsIdempotent() {
        AssistantTodo todo = savedTodo("hash");
        todo.setStatus(AssistantTodo.STATUS_DONE);
        when(todoMapper.selectById(555L)).thenReturn(todo);
        assertEquals(1, update(555L, "DONE", null).getCode(), "重复提交落在同一状态=幂等成功");
    }

    @Test
    void update_rejectsDoneOnCancelled() {
        AssistantTodo todo = savedTodo("hash");
        todo.setStatus(AssistantTodo.STATUS_CANCELLED);
        when(todoMapper.selectById(555L)).thenReturn(todo);
        assertNotEquals(1, update(555L, "DONE", null).getCode(), "已忽略的待办须先撤销回待办");
        verify(todoMapper, never()).updateById(any());
    }

    @Test
    void update_rejectsCancelledOnDone() {
        AssistantTodo todo = savedTodo("hash");
        todo.setStatus(AssistantTodo.STATUS_DONE);
        when(todoMapper.selectById(555L)).thenReturn(todo);
        assertNotEquals(1, update(555L, "CANCELLED", null).getCode(), "已完成的待办须先撤销回待办");
        verify(todoMapper, never()).updateById(any());
    }

    @Test
    void update_reopensFromDone() {
        AssistantTodo todo = savedTodo("hash");
        todo.setStatus(AssistantTodo.STATUS_DONE);
        when(todoMapper.selectById(555L)).thenReturn(todo);
        assertEquals(1, update(555L, "REOPEN", null).getCode());
        assertEquals(AssistantTodo.STATUS_OPEN, todo.getStatus());
    }

    @Test
    void update_editOnOpenRewritesItemAndHash() {
        AssistantTodo todo = savedTodo(hashOf("订门票", "7001", "小王", null));
        todo.setEvidenceMsgId("7001");
        todo.setOwnerEvidence("小王");
        when(todoMapper.selectById(555L)).thenReturn(todo);
        assertEquals(1, update(555L, "EDIT", "改成明晚订门票").getCode());
        ArgumentCaptor<AssistantTodo> captor = ArgumentCaptor.forClass(AssistantTodo.class);
        verify(todoMapper).updateById(captor.capture());
        assertEquals("改成明晚订门票", captor.getValue().getItem());
        assertEquals(hashOf("改成明晚订门票", "7001", "小王", null), captor.getValue().getContentHash(),
                "编辑后重算内容 hash，保持同候选幂等判定准确");
    }

    @Test
    void update_rejectsEditOnDone() {
        AssistantTodo todo = savedTodo("hash");
        todo.setStatus(AssistantTodo.STATUS_DONE);
        when(todoMapper.selectById(555L)).thenReturn(todo);
        assertNotEquals(1, update(555L, "EDIT", "改内容").getCode(), "仅待完成状态可编辑");
        verify(todoMapper, never()).updateById(any());
    }

    @Test
    void update_rejectsForeignTodo() {
        AssistantTodo todo = savedTodo("hash");
        todo.setUserId("999");
        when(todoMapper.selectById(555L)).thenReturn(todo);
        assertNotEquals(1, update(555L, "DONE", null).getCode(), "非本人待办不可操作");
    }
}
