package com.xzll.business.service.impl;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ObjectNode;
import com.xzll.business.config.nacos.AssistantAiConfig;
import com.xzll.business.dto.request.AssistantTaskCreateDTO;
import com.xzll.business.dto.response.AssistantTaskVO;
import com.xzll.business.entity.mysql.AssistantTask;
import com.xzll.business.mapper.AssistantTaskMapper;
import com.xzll.business.service.AiServiceClient;
import com.xzll.business.service.AssistantMessageReader;
import com.xzll.business.service.AssistantSseHub;
import com.xzll.business.service.AssistantTaskService;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.util.msgId.SnowflakeIdService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * IM消息助手任务服务实现（A 批：个人总结）。
 *
 * 幂等与补偿纪律（开发方案 §5.1/§7.3）：
 * - Java 先保存任务（含待派发状态），再发起 HTTP；超时用同一 taskId 重投，不新建任务；
 * - Python 受理后 Java 才置 RUNNING；回调经状态与代次检查后落库；
 * - SSE 连接断开不删除任务，重连读取已保存状态。
 */
@Slf4j
@Service
public class AssistantTaskServiceImpl implements AssistantTaskService {

    private static final ObjectMapper MAPPER = new ObjectMapper();
    /** 支持的任务类型（B 批加入 QUESTION；C 批加入 EXTRACT_TODOS——Flutter extractTodos 入口） */
    private static final Set<String> SUPPORTED_TASK_TYPES = Set.of("SUMMARY", "QUESTION", "EXTRACT_TODOS");
    /** 时间范围上限（毫秒）：31 天 */
    private static final long MAX_RANGE_MS = 31L * 24 * 3600 * 1000;
    /** RUNNING 视为挂起的阈值（毫秒） */
    private static final long STUCK_THRESHOLD_MS = 5 * 60 * 1000L;

    @Resource
    private AssistantTaskMapper taskMapper;

    @Resource
    private AssistantMessageReader messageReader;

    @Resource
    private AiServiceClient aiServiceClient;

    @Resource
    private AssistantSseHub sseHub;

    @Resource
    private AssistantAiConfig aiConfig;

    @Resource
    private SnowflakeIdService snowflakeIdService;

    @Resource
    private com.xzll.business.service.AssistantIndexService indexService;

    @Resource
    private com.xzll.business.service.AssistantGroupAnswerPublisher groupAnswerPublisher;

    @Resource
    private com.xzll.business.service.impl.AssistantScopeService scopeService;

    private final ExecutorService dispatcher = Executors.newFixedThreadPool(2, r -> {
        Thread t = new Thread(r, "assistant-dispatch");
        t.setDaemon(true);
        return t;
    });

    // ------------------------------------------------------------ 用户接口

    @Override
    public WebBaseResponse<AssistantTaskVO> createTask(String userId, AssistantTaskCreateDTO dto) {
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        if (dto == null || isBlank(dto.getClientRequestId())) {
            return WebBaseResponse.returnResultError("clientRequestId 必填");
        }
        // M3：scope=ALL 跨会话聚合问答（chatId 置空）；默认 CHAT 单会话
        boolean scopeAll = "ALL".equals(dto.getScope());
        if (!scopeAll && isBlank(dto.getChatId())) {
            return WebBaseResponse.returnResultError("chatId 必填");
        }
        if (scopeAll && !"QUESTION".equals(dto.getTaskType())) {
            return WebBaseResponse.returnResultError("跨会话检索仅支持提问");
        }
        String taskType = dto.getTaskType() == null ? "SUMMARY" : dto.getTaskType();
        if (!SUPPORTED_TASK_TYPES.contains(taskType)) {
            return WebBaseResponse.returnResultError("暂不支持的任务类型: " + taskType);
        }
        if ("QUESTION".equals(taskType)) {
            if (isBlank(dto.getQuestion())) {
                return WebBaseResponse.returnResultError("问题不能为空");
            }
            if (dto.getQuestion().length() > 1000) {
                return WebBaseResponse.returnResultError("问题过长（最多1000字）");
            }
        }
        if (dto.getRangeStartMs() == null || dto.getRangeEndMs() == null
                || dto.getRangeStartMs() >= dto.getRangeEndMs()) {
            return WebBaseResponse.returnResultError("时间范围无效（左闭右开）");
        }
        // B 批契约：问答 rangeStart=0 表达"不限起点"，取数边界由授权+任务上界控制，
        // 不按范围跨度截断（App 固定发 0，护栏只约束总结/待办）
        if (!"QUESTION".equals(taskType)
                && dto.getRangeEndMs() - dto.getRangeStartMs() > MAX_RANGE_MS) {
            return WebBaseResponse.returnResultError("时间范围过大，请缩小后重试");
        }
        if (scopeAll) {
            // M3 契约收口（复核"首用场景"）：首次使用不再要求已有授权——
            // dispatch 的 currentAuthorizedChats 会对本人当前全部可见会话
            // 自动建授权+异步回填；完全无会话的新用户由 dispatch 兜底报错
        } else if (!messageReader.userCanAccessChat(userId, dto.getChatId())) {
            return WebBaseResponse.returnResultError("无权访问此会话");
        }

        // 幂等：同用户同 clientRequestId 复用已有任务（超时重试不新建）
        AssistantTask existing = taskMapper.selectOne(new LambdaQueryWrapper<AssistantTask>()
                .eq(AssistantTask::getUserId, userId)
                .eq(AssistantTask::getClientRequestId, dto.getClientRequestId())
                .last("LIMIT 1"));
        if (existing != null) {
            return WebBaseResponse.returnResultSuccess(toVO(existing));
        }

        // scope=ALL：无单一会话，不取单会话上界快照（rangeEnd 即创建时刻边界）；
        // 各会话的清空水位/授权下界在读取时按会话现算（AssistantMessageReader）
        boolean groupChat = !scopeAll && messageReader.isGroupChat(dto.getChatId());
        long[] upperBound = scopeAll ? null
                : messageReader.latestMessageRef(dto.getChatId(), groupChat);

        AssistantTask task = new AssistantTask();
        task.setId(Long.parseLong(snowflakeIdService.generateSimpleMessageId()));
        task.setClientRequestId(dto.getClientRequestId());
        task.setUserId(userId);
        task.setChatId(scopeAll ? "" : dto.getChatId());
        task.setChatType(scopeAll ? AssistantTask.CHAT_TYPE_C2C
                : (groupChat ? AssistantTask.CHAT_TYPE_GROUP : AssistantTask.CHAT_TYPE_C2C));
        task.setTaskType(taskType);
        task.setRangeStartMs(dto.getRangeStartMs());
        task.setRangeEndMs(dto.getRangeEndMs());
        if (upperBound != null) {
            task.setUpperBoundTimeMs(upperBound[0]);
            task.setUpperBoundMsgId(String.valueOf(upperBound[1]));
        }
        if ("QUESTION".equals(taskType)) {
            task.setQuestion(dto.getQuestion());
            // F01：追问历史失效过滤必须在 range/upperBound 就位后执行
            // （核验依赖任务边界：撤回/清空/上界/伪造跨会话的旧回答不得重新进入模型）
            if (dto.getHistory() != null) {
                try {
                    List<Map<String, Object>> sanitized = sanitizeHistory(dto.getHistory(), task);
                    if (!sanitized.isEmpty()) {
                        task.setHistoryJson(MAPPER.writeValueAsString(sanitized));
                    }
                } catch (Exception e) {
                    log.warn("追问历史核验失败（降级为无历史）", e);
                }
            }
        }
        task.setStatus(AssistantTask.STATUS_ACCEPTED);
        task.setGeneration(0);
        task.setDispatchStatus(AssistantTask.DISPATCH_PENDING);
        task.setDispatchAttempts(0);
        // 先持久化任务与待派发记录，再发起 HTTP（失败交给补偿扫描）
        try {
            taskMapper.insert(task);
        } catch (org.springframework.dao.DuplicateKeyException e) {
            // 并发同键：回读已有任务返回（幂等语义补完）
            log.info("助手任务并发同键回读 user={} clientRequestId={}", userId, dto.getClientRequestId());
            AssistantTask winner = taskMapper.selectOne(new LambdaQueryWrapper<AssistantTask>()
                    .eq(AssistantTask::getUserId, userId)
                    .eq(AssistantTask::getClientRequestId, dto.getClientRequestId())
                    .last("LIMIT 1"));
            if (winner != null) {
                return WebBaseResponse.returnResultSuccess(toVO(winner));
            }
            return WebBaseResponse.returnResultError("任务创建冲突，请重试");
        }
        log.info("助手任务已受理 taskId={} user={} chat={} type={} range=[{},{}]",
                task.getId(), userId, dto.getChatId(), taskType, dto.getRangeStartMs(), dto.getRangeEndMs());

        AssistantTask snapshot = task;
        dispatcher.submit(() -> {
            try {
                dispatch(snapshot);
            } catch (Exception e) {
                log.warn("助手任务首次派发失败（等待补偿重扫） taskId={}", snapshot.getId(), e);
            }
        });
        return WebBaseResponse.returnResultSuccess(toVO(task));
    }

    @Override
    public WebBaseResponse<AssistantTaskVO> getTask(String userId, String taskId) {
        AssistantTask task = loadOwnedTask(userId, taskId);
        if (task == null) {
            return WebBaseResponse.returnResultError("任务不存在");
        }
        return WebBaseResponse.returnResultSuccess(toVO(task));
    }

    @Override
    public WebBaseResponse<java.util.List<AssistantTaskVO>> history(String userId, String chatId, Integer limit) {
        int n = (limit == null || limit <= 0) ? 30 : Math.min(limit, 50);
        LambdaQueryWrapper<AssistantTask> qw = new LambdaQueryWrapper<AssistantTask>()
                .eq(AssistantTask::getUserId, userId)
                .eq(AssistantTask::getStatus, AssistantTask.STATUS_SUCCEEDED)
                .eq(chatId != null && !chatId.isBlank(), AssistantTask::getChatId, chatId)
                .orderByDesc(AssistantTask::getCreatedAt)
                .last("LIMIT " + n);
        java.util.List<AssistantTaskVO> items = new java.util.ArrayList<>();
        for (AssistantTask t : taskMapper.selectList(qw)) {
            items.add(toVO(t));
        }
        return WebBaseResponse.returnResultSuccess(items);
    }

    @Override
    public WebBaseResponse<AssistantTaskVO> cancelTask(String userId, String taskId) {
        AssistantTask task = loadOwnedTask(userId, taskId);
        if (task == null) {
            return WebBaseResponse.returnResultError("任务不存在");
        }
        boolean updated = taskMapper.update(null, new LambdaUpdateWrapper<AssistantTask>()
                .eq(AssistantTask::getId, task.getId())
                .in(AssistantTask::getStatus, AssistantTask.STATUS_ACCEPTED, AssistantTask.STATUS_RUNNING)
                .set(AssistantTask::getStatus, AssistantTask.STATUS_CANCELLED)
                .set(AssistantTask::getDispatchStatus, AssistantTask.DISPATCH_FAILED)) > 0;
        if (!updated) {
            return WebBaseResponse.returnResultSuccess(toVO(load(taskId)));
        }
        // 尽力通知 Python；Python 未收到时任务已终态，其作业会被租约过期或取消接口回收
        dispatcher.submit(() -> {
            try {
                aiServiceClient.cancelJob(taskId);
            } catch (Exception e) {
                log.warn("通知Python取消失败（不影响Java侧终态） taskId={}", taskId, e);
            }
        });
        sseHub.completeTask(taskId, AssistantTask.STATUS_CANCELLED, task.getGeneration() == null ? 0 : task.getGeneration());
        return WebBaseResponse.returnResultSuccess(toVO(load(taskId)));
    }

    // ------------------------------------------------------------ 内部回调

    @Override
    public WebBaseResponse<Boolean> handleCallback(String taskId, JsonNode body) {
        AssistantTask task = load(taskId);
        if (task == null) {
            return WebBaseResponse.returnResultError("任务不存在");
        }
        if (isTerminal(task.getStatus())) {
            // 重复回调幂等接受，不再覆盖
            return WebBaseResponse.returnResultSuccess(true);
        }
        String status = body.path("status").asText("");
        if (!AssistantTask.STATUS_SUCCEEDED.equals(status)
                && !AssistantTask.STATUS_FAILED.equals(status)
                && !AssistantTask.STATUS_CANCELLED.equals(status)) {
            return WebBaseResponse.returnResultError("回调状态非法: " + status);
        }
        // 代次校验（契约 §3）：旧代次的回调不能覆盖新代次结果
        int callbackGeneration = body.path("generation").asInt(0);
        int currentGeneration = task.getGeneration() == null ? 0 : task.getGeneration();
        if (callbackGeneration < currentGeneration) {
            log.warn("拒绝过期回调 taskId={} 回调代次={} 当前代次={}", taskId, callbackGeneration, currentGeneration);
            return WebBaseResponse.returnResultError("回调代次过期");
        }
        LambdaUpdateWrapper<AssistantTask> update = new LambdaUpdateWrapper<AssistantTask>()
                .eq(AssistantTask::getId, task.getId())
                .in(AssistantTask::getStatus, AssistantTask.STATUS_ACCEPTED, AssistantTask.STATUS_RUNNING)
                .set(AssistantTask::getStatus, status)
                .set(AssistantTask::getDispatchStatus, AssistantTask.DISPATCH_DISPATCHED)
                .set(AssistantTask::getGeneration, body.path("generation").asInt(0))
                .set(AssistantTask::getModelName, textOrNull(body.path("modelName")));
        if (AssistantTask.STATUS_SUCCEEDED.equals(status)) {
            update.set(AssistantTask::getResultJson, body.path("result").toString());
            if (body.hasNonNull("usage")) {
                update.set(AssistantTask::getUsageJson, body.path("usage").toString());
            }
        } else {
            update.set(AssistantTask::getErrorCode, textOrNull(body.path("errorCode")));
            update.set(AssistantTask::getErrorMsg, textOrNull(body.path("errorMessage")));
        }
        boolean updated = taskMapper.update(null, update) > 0;
        if (updated) {
            log.info("助手任务回调落库 taskId={} status={} generation={}",
                    taskId, status, body.path("generation").asInt(0));
            sseHub.completeTask(taskId, status, body.path("generation").asInt(0));
            // D 批：群公开任务成功 → 按普通群消息链路发布完整回答（稳定回复消息ID幂等）
            if (AssistantTask.STATUS_SUCCEEDED.equals(status)
                    && AssistantTask.CHAT_MODE_GROUP_PUBLIC.equals(task.getMode())) {
                // 内存对象与 DB 同步：publish 读 task.resultJson，不同步会读到 null 跳过发布
                // （2026-10-05 群@验收实录：DB 已写但旧对象 resultJson=null → "群回答内容为空"）
                task.setResultJson(body.path("result").toString());
                try {
                    groupAnswerPublisher.publishGroupAnswer(task);
                } catch (Exception e) {
                    log.warn("群回答发布触发失败（补偿兜底） taskId={}", taskId, e);
                }
            }
        }
        return WebBaseResponse.returnResultSuccess(true);
    }

    // ------------------------------------------------------------ 补偿

    @Override
    @Scheduled(fixedDelayString = "${assistant.ai.dispatchRescanMs:10000}")
    public void dispatchPendingTasks() {
        List<AssistantTask> pending = taskMapper.selectList(new LambdaQueryWrapper<AssistantTask>()
                .eq(AssistantTask::getDispatchStatus, AssistantTask.DISPATCH_PENDING)
                .and(w -> w.isNull(AssistantTask::getNextDispatchTime)
                        .or().le(AssistantTask::getNextDispatchTime, LocalDateTime.now()))
                .orderByAsc(AssistantTask::getId)
                .last("LIMIT 20"));
        for (AssistantTask task : pending) {
            try {
                dispatch(task);
            } catch (Exception e) {
                log.warn("补偿派发失败 taskId={}", task.getId(), e);
            }
        }
    }

    @Override
    @Scheduled(fixedDelayString = "${assistant.ai.stuckRescanMs:60000}")
    public void recoverStuckTasks() {
        // R0-1：与发布补偿同一约定——updated_at 是 DB 会话时区字面量，阈值用 DB
        // 时钟（NOW(3)）计算，JVM/容器时区不参与比较（STUCK_THRESHOLD_MS 为常量，
        // 无注入面）。
        List<AssistantTask> stuck = taskMapper.selectList(new LambdaQueryWrapper<AssistantTask>()
                .eq(AssistantTask::getStatus, AssistantTask.STATUS_RUNNING)
                .apply("updated_at < NOW(3) - INTERVAL " + (STUCK_THRESHOLD_MS / 1000) + " SECOND")
                .last("LIMIT 20"));
        for (AssistantTask task : stuck) {
            try {
                AiServiceClient.AiResponse resp = aiServiceClient.jobStatus(task.getId().toString());
                String status = resp.body == null ? "" : resp.body.path("status").asText("");
                if (isTerminal(status)) {
                    ObjectNode body = MAPPER.createObjectNode();
                    body.put("status", status);
                    body.put("generation", resp.body.path("generation").asInt(0));
                    if (resp.body.hasNonNull("result")) {
                        body.set("result", resp.body.path("result"));
                    }
                    if (resp.body.hasNonNull("usage")) {
                        body.set("usage", resp.body.path("usage"));
                    }
                    if (resp.body.hasNonNull("error")) {
                        body.put("errorCode", resp.body.path("error").path("code").asText(null));
                        body.put("errorMessage", resp.body.path("error").path("message").asText(null));
                    }
                    handleCallback(task.getId().toString(), body);
                }
            } catch (Exception e) {
                log.debug("补查挂起任务失败 taskId={}", task.getId(), e);
            }
        }
    }

    // ------------------------------------------------------------ 派发

    /** 幂等提交到 Python：同 taskId 重复提交复用作业。失败按退避留在待派发队列。 */
    private synchronized void dispatch(AssistantTask task) throws Exception {
        AssistantTask current = load(task.getId().toString());
        if (current == null || !AssistantTask.DISPATCH_PENDING.equals(current.getDispatchStatus())
                || isTerminal(current.getStatus())) {
            return;
        }
        Map<String, Object> request = new HashMap<>();
        request.put("chatId", current.getChatId());
        request.put("chatType", current.getChatType());
        request.put("rangeStartMs", current.getRangeStartMs());
        request.put("rangeEndMs", current.getRangeEndMs());
        request.put("actorId", current.getUserId());
        if (current.getUpperBoundMsgId() != null) {
            request.put("messageUpperBoundMsgId", current.getUpperBoundMsgId());
            request.put("messageUpperBoundTimeMs", current.getUpperBoundTimeMs());
        }
        // B 批：问答任务携带问题与追问历史（从任务行恢复，补偿重投不丢）
        if (current.getQuestion() != null) {
            request.put("question", current.getQuestion());
        }
        if (current.getHistoryJson() != null) {
            try {
                request.put("history", MAPPER.readValue(current.getHistoryJson(), List.class));
                // F01：核验后的追问历史送模型留痕（与 Python 侧 task_input 轨迹对账）
                log.info("问答历史已随派发送达 taskId={} history={}",
                        current.getId(), current.getHistoryJson());
            } catch (Exception e) {
                log.warn("追问历史解析失败（降级为无历史） taskId={}", current.getId(), e);
            }
        }
        // B 批：个人助手首次使用即建索引授权（总结/问答通用），QUESTION 依赖授权取数
        try {
            if (current.getChatId() == null || current.getChatId().isBlank()) {
                // M3 scope=ALL：授权集合=本人当前全部可见会话（契约收口：未用过
                // 助手的会话自动建授权+异步回填）；现算，撤销/退群即刻失效
                var chats = scopeService.currentAuthorizedChats(current.getUserId());
                if (chats.isEmpty()) {
                    throw new IllegalStateException("用户暂无可跨会话检索的授权");
                }
                request.put("scope", "ALL");
                request.put("grantIds", chats.stream()
                        .map(com.xzll.business.service.impl.AssistantScopeService.AuthorizedChat::grantId)
                        .toList());
            } else if (AssistantTask.CHAT_MODE_GROUP_PUBLIC.equals(current.getMode())) {
                // D 批：群公开任务使用群公开授权（不借用任何个人上下文）
                String groupGrantId = indexService.getActiveGroupGrantId(current.getChatId());
                if (groupGrantId != null) {
                    request.put("grantId", groupGrantId);
                }
            } else {
                var grant = indexService.ensurePersonalGrant(
                        current.getUserId(), current.getChatId(), current.getChatType());
                request.put("grantId", grant.getId().toString());
            }
        } catch (Exception e) {
            log.warn("索引授权解析失败（不阻塞任务派发） taskId={}", current.getId(), e);
        }
        ObjectNode payload = MAPPER.createObjectNode();
        payload.put("taskId", current.getId().toString());
        payload.put("taskType", current.getTaskType());
        payload.put("mode", current.getMode() == null ? "PERSONAL" : current.getMode());
        payload.set("request", MAPPER.valueToTree(request));

        AiServiceClient.AiResponse resp;
        try {
            resp = aiServiceClient.submitJob(MAPPER.writeValueAsString(payload));
        } catch (Exception e) {
            markDispatchRetry(current, "AI服务不可达: " + e.getMessage());
            return;
        }
        if (resp.accepted()) {
            taskMapper.update(null, new LambdaUpdateWrapper<AssistantTask>()
                    .eq(AssistantTask::getId, current.getId())
                    .eq(AssistantTask::getDispatchStatus, AssistantTask.DISPATCH_PENDING)
                    .set(AssistantTask::getDispatchStatus, AssistantTask.DISPATCH_DISPATCHED)
                    .set(AssistantTask::getStatus, AssistantTask.STATUS_RUNNING)
                    .set(AssistantTask::getDispatchAttempts, current.getDispatchAttempts() + 1)
                    .set(AssistantTask::getGeneration, resp.body.path("generation").asInt(0)));
            log.info("助手任务已派发 taskId={} http={}", current.getId(), resp.httpStatus);
            return;
        }
        markDispatchRetry(current, "AI服务返回 HTTP " + resp.httpStatus);
    }

    private void markDispatchRetry(AssistantTask task, String reason) {
        int attempts = (task.getDispatchAttempts() == null ? 0 : task.getDispatchAttempts()) + 1;
        if (attempts >= aiConfig.getDispatchMaxAttempts()) {
            taskMapper.update(null, new LambdaUpdateWrapper<AssistantTask>()
                    .eq(AssistantTask::getId, task.getId())
                    .eq(AssistantTask::getDispatchStatus, AssistantTask.DISPATCH_PENDING)
                    .set(AssistantTask::getDispatchStatus, AssistantTask.DISPATCH_FAILED)
                    .set(AssistantTask::getStatus, AssistantTask.STATUS_FAILED)
                    .set(AssistantTask::getErrorCode, "DISPATCH_FAILED")
                    .set(AssistantTask::getErrorMsg, reason)
                    .set(AssistantTask::getDispatchAttempts, attempts));
            log.warn("助手任务派发达上限置失败 taskId={} attempts={} reason={}",
                    task.getId(), attempts, reason);
            return;
        }
        long backoffMs = aiConfig.getDispatchBackoffMs() * Math.min(attempts, 6);
        taskMapper.update(null, new LambdaUpdateWrapper<AssistantTask>()
                .eq(AssistantTask::getId, task.getId())
                .eq(AssistantTask::getDispatchStatus, AssistantTask.DISPATCH_PENDING)
                .set(AssistantTask::getDispatchAttempts, attempts)
                .set(AssistantTask::getNextDispatchTime,
                        LocalDateTime.now().plusNanos(backoffMs * 1_000_000)));
        log.info("助手任务派发退避重试 taskId={} attempts={} reason={}", task.getId(), attempts, reason);
    }

    // ------------------------------------------------------------ 群提及触发（D 批）

    @Override
    public void createGroupMentionTask(String groupId, String chatId, String botUserId,
                                       String senderUserId, String msgContent,
                                       String triggerMsgId, long groupEnabledAtMs) {
        // 幂等：同一触发消息只建一个任务（复用 uk_user_client_request 唯一键）
        String clientRequestId = "mention-" + triggerMsgId;
        AssistantTask existing = taskMapper.selectOne(new LambdaQueryWrapper<AssistantTask>()
                .eq(AssistantTask::getUserId, senderUserId)
                .eq(AssistantTask::getClientRequestId, clientRequestId)
                .last("LIMIT 1"));
        if (existing != null) {
            return; // 重复事件/重复消费不新建
        }
        String question = stripMentionPrefix(msgContent);
        if (question.isBlank()) {
            return; // 只有提及没有正文：无从回答
        }
        AssistantTask task = new AssistantTask();
        task.setId(Long.parseLong(snowflakeIdService.generateSimpleMessageId()));
        task.setClientRequestId(clientRequestId);
        task.setUserId(senderUserId);
        task.setChatId(chatId);
        task.setChatType(AssistantTask.CHAT_TYPE_GROUP);
        task.setTaskType("QUESTION");
        task.setQuestion(question.length() > 1000 ? question.substring(0, 1000) : question);
        // 群公开范围：仅本次启用后产生且仍可公开使用的消息（开发方案 §2）
        task.setRangeStartMs(groupEnabledAtMs);
        task.setRangeEndMs(System.currentTimeMillis());
        task.setStatus(AssistantTask.STATUS_ACCEPTED);
        task.setGeneration(0);
        task.setDispatchStatus(AssistantTask.DISPATCH_PENDING);
        task.setDispatchAttempts(0);
        task.setMode(AssistantTask.CHAT_MODE_GROUP_PUBLIC);
        taskMapper.insert(task);
        log.info("群提及任务已受理 taskId={} group={} sender={}", task.getId(), groupId, senderUserId);
        AssistantTask snapshot = task;
        dispatcher.submit(() -> {
            try {
                dispatch(snapshot);
            } catch (Exception e) {
                log.warn("群提及任务首次派发失败（等待补偿重扫） taskId={}", snapshot.getId(), e);
            }
        });
    }

    /** 去掉 "@助手" 类提及前缀（结构化提及已在 at_user_ids，正文里的 @文本 不作为触发依据） */
    private static String stripMentionPrefix(String content) {
        if (content == null) {
            return "";
        }
        return content.replaceFirst("^\\s*@[\\S]{1,32}\\s*", "").trim();
    }

    // ------------------------------------------------------------ 工具

    private AssistantTask loadOwnedTask(String userId, String taskId) {
        AssistantTask task = load(taskId);
        if (task == null || !task.getUserId().equals(userId)) {
            // 群公开结果可见不等于他人可订阅发起人的私有事件
            return null;
        }
        return task;
    }

    private AssistantTask load(String taskId) {
        try {
            return taskMapper.selectById(Long.parseLong(taskId));
        } catch (NumberFormatException e) {
            return null;
        }
    }

    private static boolean isTerminal(String status) {
        return AssistantTask.STATUS_SUCCEEDED.equals(status)
                || AssistantTask.STATUS_FAILED.equals(status)
                || AssistantTask.STATUS_CANCELLED.equals(status);
    }

    private static boolean isBlank(String s) {
        return s == null || s.isBlank();
    }

    private static String textOrNull(JsonNode node) {
        return node.isMissingNode() || node.isNull() ? null : node.asText();
    }

    /**
     * F01（round-3）：追问历史失效过滤——assistant 条目绑定可信旧任务。
     *
     * 信任模型（普通用户输入与服务端生成回答分清）：
     * - user 条目 = 普通用户输入，与本次问题同信任级，截断后透传；
     *   不声称能阻止用户在新输入中手工重写已知文字；
     * - assistant 条目 = 服务端生成的历史回答，必须绑定可信旧任务方可进入模型：
     *   taskId 存在、属于当前用户+当前会话、QUESTION 类型、SUCCEEDED 终态；
     *   正文与引用一律以旧任务 resultJson 为准重建（客户端携带的文本/引用
     *   仅作路由提示，不作为依据——只凭一个当前可见但无关的 citation 不能
     *   保留任意旧回答）；
     * - 重建后的引用再经 readByMsgIds（范围/水位/上界/撤回/成员）复核，
     *   任一失效（撤回/清空/权限变化/越界）整条剔除；跨会话/伪造 taskId 剔除。
     */
    private List<Map<String, Object>> sanitizeHistory(List<Map<String, Object>> history,
                                                      AssistantTask task) {
        if (history == null || history.isEmpty()) {
            return List.of();
        }
        List<Map<String, Object>> recent = history.subList(
                Math.max(0, history.size() - 6), history.size());
        List<Map<String, Object>> out = new java.util.ArrayList<>();
        int keptAssistant = 0;
        for (Map<String, Object> entry : recent) {
            if (entry == null) {
                continue;
            }
            String role = String.valueOf(entry.getOrDefault("role", ""));
            String content = String.valueOf(entry.getOrDefault("content", ""));
            if (content.isBlank()) {
                continue;
            }
            if (!"assistant".equals(role)) {
                if (content.length() > 500) {
                    content = content.substring(0, 500);
                }
                Map<String, Object> keep = new java.util.HashMap<>();
                keep.put("role", "user");
                keep.put("content", content);
                out.add(keep);
                continue;
            }
            Map<String, Object> trusted = loadTrustedPriorAnswer(entry.get("taskId"), task);
            if (trusted == null) {
                continue; // 未绑定可信旧任务（缺 taskId/跨会话/他人任务/引用失效）：不进入模型
            }
            out.add(trusted);
            keptAssistant++;
        }
        log.info("追问历史核验 taskId={} 收到{}条 保留{}条(assistant={})",
                task.getId(), history.size(), out.size(), keptAssistant);
        return out;
    }

    /**
     * 按 taskId 绑定可信旧任务并从服务端存储重建回答。
     *
     * @return 重建的 assistant 条目；不可信（任何一项核验失败）返回 null
     */
    private Map<String, Object> loadTrustedPriorAnswer(Object taskIdObj, AssistantTask task) {
        String taskId = taskIdObj == null ? "" : String.valueOf(taskIdObj);
        if (taskId.isBlank() || "null".equals(taskId)) {
            return null;
        }
        AssistantTask prior = load(taskId);
        // M3：scope=ALL（chatId 空）的追问放宽为"同用户"——旧回答可来自任一会话，
        // 其引用仍须经 readByMsgIds 按当前授权集合逐条复核（下方 visibleIds.containsAll）
        boolean scopeAllFollowUp = task.getChatId() == null || task.getChatId().isBlank();
        if (prior == null
                || !task.getUserId().equals(prior.getUserId())
                || (!scopeAllFollowUp && !task.getChatId().equals(prior.getChatId()))
                || !"QUESTION".equals(prior.getTaskType())
                || !AssistantTask.STATUS_SUCCEEDED.equals(prior.getStatus())
                || prior.getResultJson() == null) {
            return null;
        }
        try {
            JsonNode result = MAPPER.readTree(prior.getResultJson());
            String answer = result.path("answer").asText("");
            List<String> cites = new java.util.ArrayList<>();
            for (JsonNode c : result.path("citations")) {
                String mid = c.path("msgId").asText("");
                if (!mid.isBlank()) {
                    cites.add(mid);
                }
            }
            if (answer.isBlank() || cites.isEmpty()) {
                return null; // 无正文或无可核实来源的旧回答：不进入模型
            }
            List<Map<String, Object>> visible = messageReader.readByMsgIds(task, cites);
            java.util.Set<String> visibleIds = new java.util.HashSet<>();
            for (Map<String, Object> v : visible) {
                visibleIds.add(String.valueOf(v.get("msgId")));
            }
            if (!visibleIds.containsAll(cites)) {
                return null; // 任一引用失效（撤回/清空/越界）→ 整条回答剔除
            }
            if (answer.length() > 500) {
                answer = answer.substring(0, 500);
            }
            Map<String, Object> keep = new java.util.HashMap<>();
            keep.put("role", "assistant");
            keep.put("content", answer);
            keep.put("citations", cites);
            return keep;
        } catch (Exception e) {
            log.warn("旧任务回答重建失败（按剔除处理） taskId={} prior={}", task.getId(), taskId, e);
            return null; // fail-closed：解析/核验异常一律剔除
        }
    }

    private AssistantTaskVO toVO(AssistantTask task) {
        AssistantTaskVO vo = new AssistantTaskVO();
        vo.setTaskId(task.getId().toString());
        vo.setStatus(task.getStatus());
        vo.setTaskType(task.getTaskType());
        vo.setChatId(task.getChatId());
        vo.setRangeStartMs(task.getRangeStartMs());
        vo.setRangeEndMs(task.getRangeEndMs());
        vo.setModelName(task.getModelName());
        vo.setQuestion(task.getQuestion());
        vo.setErrorCode(task.getErrorCode());
        vo.setErrorMsg(task.getErrorMsg());
        vo.setCreatedAtMs(task.getCreatedAt() == null ? null
                // created_at 由 DB NOW(3) 写入（+8 wall 语义，R0-1）；容器是 UTC，
                // atZone(systemDefault) 会把时间戳偏 8 小时（真机历史时间实锤）——固定 +8
                : task.getCreatedAt().atZone(java.time.ZoneId.of("Asia/Shanghai")).toInstant().toEpochMilli());
        try {
            if (task.getResultJson() != null) {
                vo.setResult(MAPPER.readTree(task.getResultJson()));
            }
            if (task.getUsageJson() != null) {
                vo.setUsage(MAPPER.readTree(task.getUsageJson()));
            }
        } catch (Exception e) {
            log.warn("任务结果解析失败 taskId={}", task.getId(), e);
        }
        return vo;
    }
}
