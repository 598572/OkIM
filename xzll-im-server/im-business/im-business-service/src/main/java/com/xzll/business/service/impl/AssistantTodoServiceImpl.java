package com.xzll.business.service.impl;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.xzll.business.entity.mysql.AssistantTask;
import com.xzll.business.entity.mysql.AssistantTodo;
import com.xzll.business.mapper.AssistantTaskMapper;
import com.xzll.business.mapper.AssistantTodoMapper;
import com.xzll.business.service.AssistantTodoService;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.util.msgId.SnowflakeIdService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import com.fasterxml.jackson.databind.JsonNode;
import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import org.springframework.data.mongodb.core.query.Criteria;
import org.springframework.data.mongodb.core.query.Query;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * 个人待办服务实现（CH12-C，开发方案 §6.3；R2 返工收紧校验）。
 *
 * 纪律：
 * - Python 不直接写 IM 业务库；只有用户在面板确认后由 Java 保存；
 * - 确认必须对应当前用户**成功的 EXTRACT_TODOS** 任务，draftId 必须存在于该任务
 *   结果的真实候选中（伪造拒绝）；来源（evidence/owner）以服务端候选为准，事项与期限允许编辑；
 * - 来源消息已撤回时拒绝保存并提示重新提取（R2：与方案一致，不再"不阻塞保存"）；
 * - 同一草稿重复提交只产生一项待办；内容冲突（顺序或并发唯一键回读）统一返回 conflict。
 */
@Slf4j
@Service
public class AssistantTodoServiceImpl implements AssistantTodoService {

    private static final com.fasterxml.jackson.databind.ObjectMapper MAPPER =
            new com.fasterxml.jackson.databind.ObjectMapper();

    @Resource
    private AssistantTodoMapper todoMapper;

    @Resource
    private AssistantTaskMapper taskMapper;

    @Resource
    private SnowflakeIdService snowflakeIdService;

    @Resource
    private org.springframework.data.mongodb.core.MongoTemplate mongoTemplate;

    @Resource
    private com.xzll.business.service.AssistantMessageReader messageReader;

    @Override
    @Transactional(rollbackFor = Exception.class)
    public WebBaseResponse<Object> confirm(String userId, com.fasterxml.jackson.databind.JsonNode body) {
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        String taskIdStr = body.path("taskId").asText(null);
        String draftId = body.path("draftId").asText(null);
        String item = body.path("item").asText(null);
        if (taskIdStr == null || draftId == null || item == null || item.isBlank()) {
            return WebBaseResponse.returnResultError("taskId/draftId/item 必填");
        }
        if (item.length() > 500) {
            return WebBaseResponse.returnResultError("事项过长（最多500字）");
        }
        long taskId;
        try {
            taskId = Long.parseLong(taskIdStr);
        } catch (NumberFormatException e) {
            return WebBaseResponse.returnResultError("taskId 非法");
        }
        // ① 归属校验：任务必须属于当前用户
        AssistantTask task = taskMapper.selectById(taskId);
        if (task == null || !task.getUserId().equals(userId)) {
            return WebBaseResponse.returnResultError("任务不存在或不属于当前用户");
        }
        // ② 类型与状态校验（R2）：只有成功的 EXTRACT_TODOS 任务才有可确认候选
        if (!"EXTRACT_TODOS".equals(task.getTaskType())) {
            return WebBaseResponse.returnResultError("任务类型不支持待办确认");
        }
        if (!AssistantTask.STATUS_SUCCEEDED.equals(task.getStatus())) {
            return WebBaseResponse.returnResultError("任务未成功完成，无有效候选");
        }
        // ③ 真实候选核对（R2）：draftId 必须存在于任务结果；来源字段以服务端为准
        JsonNode draft = findDraft(task.getResultJson(), draftId);
        if (draft == null) {
            return WebBaseResponse.returnResultError("候选不存在或已失效，请重新提取");
        }
        String evidenceMsgId = textOrNull(draft.path("evidence_msg_id"));
        String ownerEvidence = textOrNull(draft.path("owner_evidence"));
        // ④ 来源核验（F02 加强）：空来源按契约拒绝；来源必须仍满足当前权限与原任务
        //    边界（撤回/清空历史/范围/上界统一由 AssistantMessageReader 判定）——
        //    提取后清空历史、退群、范围外来源一律拒绝保存
        if (evidenceMsgId == null || evidenceMsgId.isBlank()) {
            return WebBaseResponse.returnResultError("候选缺少来源消息，请重新提取");
        }
        if (!messageReader.userCanAccessChat(userId, task.getChatId())) {
            return WebBaseResponse.returnResultError("当前无权访问该会话，请重新提取");
        }
        List<Map<String, Object>> visible = messageReader.readByMsgIds(task,
                List.of(evidenceMsgId));
        if (visible.isEmpty()) {
            return WebBaseResponse.returnResultError("候选来源消息已失效，请重新提取");
        }
        Long deadlineMs = body.path("deadlineMs").isNumber()
                ? body.path("deadlineMs").longValue() : null;
        String contentHash = sha256(item + "|" + evidenceMsgId + "|" + ownerEvidence
                + "|" + (deadlineMs == null ? "" : deadlineMs));

        // ⑤ 幂等/冲突（顺序路径）
        AssistantTodo existing = todoMapper.selectOne(new LambdaQueryWrapper<AssistantTodo>()
                .eq(AssistantTodo::getTaskId, taskId)
                .eq(AssistantTodo::getDraftId, draftId)
                .last("LIMIT 1"));
        if (existing != null) {
            return resolveExisting(existing, contentHash);
        }

        AssistantTodo todo = new AssistantTodo();
        todo.setId(Long.parseLong(snowflakeIdService.generateSimpleMessageId()));
        todo.setUserId(userId);
        todo.setTaskId(taskId);
        todo.setDraftId(draftId);
        todo.setContentHash(contentHash);
        todo.setItem(item);
        todo.setOwnerEvidence(ownerEvidence);
        todo.setDeadlineMs(deadlineMs);
        todo.setEvidenceMsgId(evidenceMsgId);
        todo.setStatus(AssistantTodo.STATUS_OPEN);
        try {
            todoMapper.insert(todo);
        } catch (org.springframework.dao.DuplicateKeyException e) {
            // ⑤ 并发重复确认：回读后与顺序提交同判（R2：补 hash 冲突判定）
            AssistantTodo winner = todoMapper.selectOne(new LambdaQueryWrapper<AssistantTodo>()
                    .eq(AssistantTodo::getTaskId, taskId)
                    .eq(AssistantTodo::getDraftId, draftId)
                    .last("LIMIT 1"));
            if (winner == null) {
                return WebBaseResponse.returnResultError("保存冲突，请重试");
            }
            return resolveExisting(winner, contentHash);
        }
        log.info("待办已确认保存 todoId={} user={} task={} draft={}", todo.getId(), userId, taskId, draftId);
        return WebBaseResponse.returnResultSuccess(existing(todo));
    }

    /** 既有记录解析：同内容=幂等返回；不同内容=冲突（顺序/并发共用）。 */
    private WebBaseResponse<Object> resolveExisting(AssistantTodo existing, String contentHash) {
        if (existing.getContentHash().equals(contentHash)) {
            return WebBaseResponse.returnResultSuccess(existing(existing));
        }
        Map<String, Object> data = existing(existing);
        data.put("conflict", true);
        data.put("conflictMsg", "该候选已保存为其他内容，请勿重复编辑提交");
        return WebBaseResponse.returnResultSuccess(data);
    }

    /** 在任务结果中查找真实候选；任务结果不可解析或无候选返回 null。 */
    private JsonNode findDraft(String resultJson, String draftId) {
        if (resultJson == null || resultJson.isBlank()) {
            return null;
        }
        try {
            JsonNode drafts = MAPPER.readTree(resultJson).path("drafts");
            if (!drafts.isArray()) {
                return null;
            }
            for (JsonNode d : drafts) {
                if (draftId.equals(d.path("draft_id").asText(null))) {
                    return d;
                }
            }
            return null;
        } catch (Exception e) {
            return null;
        }
    }

    /** 来源消息当前是否可见（未撤回）；查不到按不可见处理（fail-closed）。 */
    private boolean evidenceSourceVisible(String chatId, String evidenceMsgId) {
        try {
            boolean groupChat = com.xzll.common.util.ChatIdUtils.isGroupChat(chatId);
            Criteria base = new Criteria().andOperator(
                    Criteria.where("chatId").is(chatId),
                    Criteria.where("msgId").is(evidenceMsgId),
                    new Criteria().orOperator(
                            Criteria.where("withdrawFlag").is(0),
                            Criteria.where("withdrawFlag").exists(false)));
            long count = groupChat
                    ? mongoTemplate.count(new Query(base), ImGroupMsgRecordMongo.class)
                    : mongoTemplate.count(new Query(base), ImC2CMsgRecordMongo.class);
            return count > 0;
        } catch (Exception e) {
            log.warn("候选来源可见性检查失败（按不可见处理） evidence={}", evidenceMsgId, e);
            return false;
        }
    }

    @Override
    public WebBaseResponse<Object> list(String userId, String status) {
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        List<AssistantTodo> todos = todoMapper.selectList(new LambdaQueryWrapper<AssistantTodo>()
                .eq(AssistantTodo::getUserId, userId)
                .eq(status != null && !status.isBlank(), AssistantTodo::getStatus, status)
                .orderByDesc(AssistantTodo::getId)
                .last("LIMIT 200"));
        return WebBaseResponse.returnResultSuccess(Map.of("todos", todos));
    }

    /**
     * M1-c 待办状态变更/编辑：DONE=完成、CANCELLED=忽略、REOPEN=撤销回待办、EDIT=编辑事项。
     * 归属强校验（仅本人）；非法跨状态流转拒绝；重复提交落在同一状态幂等成功；
     * EDIT 仅 OPEN 可改，改后重算 contentHash 保持"同候选同内容"幂等判定准确。
     */
    @Override
    public WebBaseResponse<Object> update(String userId, JsonNode body) {
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        String todoIdStr = body.path("todoId").asText(null);
        String action = body.path("action").asText(null);
        if (todoIdStr == null || action == null) {
            return WebBaseResponse.returnResultError("todoId/action 必填");
        }
        long todoId;
        try {
            todoId = Long.parseLong(todoIdStr);
        } catch (NumberFormatException e) {
            return WebBaseResponse.returnResultError("todoId 非法");
        }
        AssistantTodo todo = todoMapper.selectById(todoId);
        if (todo == null || !todo.getUserId().equals(userId)) {
            return WebBaseResponse.returnResultError("待办不存在或不属于当前用户");
        }
        String status = todo.getStatus();
        switch (action) {
            case "DONE" -> {
                if (AssistantTodo.STATUS_CANCELLED.equals(status)) {
                    return WebBaseResponse.returnResultError("已忽略的待办请先撤销回待办");
                }
                if (!AssistantTodo.STATUS_DONE.equals(status)) {
                    todo.setStatus(AssistantTodo.STATUS_DONE);
                }
            }
            case "CANCELLED" -> {
                if (AssistantTodo.STATUS_DONE.equals(status)) {
                    return WebBaseResponse.returnResultError("已完成的待办请先撤销回待办");
                }
                if (!AssistantTodo.STATUS_CANCELLED.equals(status)) {
                    todo.setStatus(AssistantTodo.STATUS_CANCELLED);
                }
            }
            case "REOPEN" -> {
                if (!AssistantTodo.STATUS_OPEN.equals(status)) {
                    todo.setStatus(AssistantTodo.STATUS_OPEN);
                }
            }
            case "EDIT" -> {
                if (!AssistantTodo.STATUS_OPEN.equals(status)) {
                    return WebBaseResponse.returnResultError("仅待完成状态可编辑");
                }
                String item = body.path("item").asText(null);
                if (item == null || item.isBlank()) {
                    return WebBaseResponse.returnResultError("item 必填");
                }
                if (item.length() > 500) {
                    return WebBaseResponse.returnResultError("事项过长（最多500字）");
                }
                todo.setItem(item);
                todo.setContentHash(sha256(item + "|" + nullToEmpty(todo.getEvidenceMsgId())
                        + "|" + nullToEmpty(todo.getOwnerEvidence())
                        + "|" + (todo.getDeadlineMs() == null ? "" : todo.getDeadlineMs())));
            }
            default -> {
                return WebBaseResponse.returnResultError("不支持的 action: " + action);
            }
        }
        todo.setUpdatedAt(java.time.LocalDateTime.now());
        todoMapper.updateById(todo);
        log.info("待办已更新 todoId={} user={} action={} status={}", todoId, userId, action, todo.getStatus());
        return WebBaseResponse.returnResultSuccess(existing(todo));
    }

    private static String nullToEmpty(String s) {
        return s == null ? "" : s;
    }

    private Map<String, Object> existing(AssistantTodo todo) {
        Map<String, Object> data = new HashMap<>();
        data.put("todoId", todo.getId().toString());
        data.put("item", todo.getItem());
        data.put("status", todo.getStatus());
        data.put("deadlineMs", todo.getDeadlineMs());
        data.put("evidenceMsgId", todo.getEvidenceMsgId());
        return data;
    }

    private static String textOrNull(com.fasterxml.jackson.databind.JsonNode node) {
        return node.isMissingNode() || node.isNull() ? null : node.asText();
    }

    private static String sha256(String s) {
        try {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            byte[] hash = digest.digest(s.getBytes(StandardCharsets.UTF_8));
            StringBuilder sb = new StringBuilder();
            for (byte b : hash) {
                sb.append(String.format("%02x", b));
            }
            return sb.toString();
        } catch (Exception e) {
            throw new IllegalStateException("SHA-256 不可用", e);
        }
    }
}
