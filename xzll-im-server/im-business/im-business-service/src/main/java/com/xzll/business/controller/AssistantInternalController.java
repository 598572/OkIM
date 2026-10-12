package com.xzll.business.controller;

import com.fasterxml.jackson.databind.JsonNode;
import com.xzll.business.config.nacos.AssistantAiConfig;
import com.xzll.business.entity.mysql.AssistantTask;
import com.xzll.business.mapper.AssistantTaskMapper;
import com.xzll.business.service.AssistantMessageReader;
import com.xzll.business.service.AssistantTaskService;
import com.xzll.business.service.impl.AssistantIndexServiceImpl;
import com.xzll.common.pojo.base.WebBaseResponse;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * 助手内部接口：仅供 Python AI 服务取数与回调。
 *
 * 双密钥纪律（开发方案 §5.2 + ch9 内部鉴权）：
 * - x-internal-key：ch9 内部密钥，由 im-common InternalAuthFilter 统一校验（本类不再重复）；
 * - x-ai-service-token：AI 服务专用密钥。网关会向所有下游注入 x-internal-key，
 *   持有合法 JWT 的用户经网关也带得上它；但网关不注入 x-ai-service-token，
 *   因此本接口无法被用户通路伪造。密钥未配置时 fail-open（仅限本地开发）。
 *
 * 错误语义（与 Python 侧 java_client._check 配套）：
 * - HTTP 200 + code!=1：业务拒绝（授权失效/任务不存在等）——Python 侧不可重试；
 * - HTTP 503：瞬时故障（存储异常等）——Python 侧按可重试 INTERNAL_ERROR 处理。
 */
@Slf4j
@RestController
@RequestMapping("/api/assistant/internal")
public class AssistantInternalController {

    @Resource
    private AssistantTaskMapper taskMapper;

    @Resource
    private AssistantMessageReader messageReader;

    @Resource
    private AssistantTaskService assistantTaskService;

    @Resource
    private AssistantAiConfig aiConfig;

    @Resource
    private AssistantIndexServiceImpl indexService;

    @Resource
    private com.xzll.business.service.impl.AssistantProfileService profileService;

    // ------------------------------------------------------------ 个人数据（只读，身份取任务归属）

    /**
     * 本人社交概览（好友数/所在群及成员数；问答工具 get_my_stats 用）。
     * 只读聚合，仅返回任务归属人自己的数据——不接受任何 userId 参数。
     */
    @PostMapping("/profile/stats")
    public ResponseEntity<WebBaseResponse<Map<String, Object>>> profileStats(
            @RequestBody Map<String, Object> body) {
        String authError = requireAiServiceToken();
        if (authError != null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError(authError));
        }
        String taskId = str(body.get("taskId"));
        AssistantTask task = taskId == null ? null : loadTask(taskId);
        if (task == null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError("任务不存在: " + taskId));
        }
        String modeGuard = rejectGroupPublicProfile(task);
        if (modeGuard != null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError(modeGuard));
        }
        try {
            return ResponseEntity.ok(WebBaseResponse.returnResultSuccess(
                    profileService.myStats(task.getUserId())));
        } catch (Exception e) {
            log.error("助手个人概览查询异常 taskId={}", taskId, e);
            return transientError("查询暂时失败，请重试");
        }
    }

    /** 我的朋友圈帖子（round-7 工具 get_my_moments 用；只读、仅本人） */
    @PostMapping("/profile/recent-moments")
    public ResponseEntity<WebBaseResponse<Map<String, Object>>> recentMoments(
            @RequestBody Map<String, Object> body) {
        String authError = requireAiServiceToken();
        if (authError != null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError(authError));
        }
        String taskId = str(body.get("taskId"));
        AssistantTask task = taskId == null ? null : loadTask(taskId);
        if (task == null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError("任务不存在: " + taskId));
        }
        String modeGuard = rejectGroupPublicProfile(task);
        if (modeGuard != null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError(modeGuard));
        }
        try {
            return ResponseEntity.ok(WebBaseResponse.returnResultSuccess(
                    Map.of("moments", profileService.recentMoments(task.getUserId()))));
        } catch (Exception e) {
            log.error("助手朋友圈查询异常 taskId={}", taskId, e);
            return transientError("查询暂时失败，请重试");
        }
    }

    /** 最近联系人（round-5 工具 get_recent_contacts 用；只读、仅本人） */
    @PostMapping("/profile/recent-contacts")
    public ResponseEntity<WebBaseResponse<Map<String, Object>>> recentContacts(
            @RequestBody Map<String, Object> body) {
        String authError = requireAiServiceToken();
        if (authError != null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError(authError));
        }
        String taskId = str(body.get("taskId"));
        AssistantTask task = taskId == null ? null : loadTask(taskId);
        if (task == null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError("任务不存在: " + taskId));
        }
        String modeGuard = rejectGroupPublicProfile(task);
        if (modeGuard != null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError(modeGuard));
        }
        try {
            return ResponseEntity.ok(WebBaseResponse.returnResultSuccess(
                    Map.of("contacts", profileService.recentContacts(task.getUserId()))));
        } catch (Exception e) {
            log.error("助手最近联系人查询异常 taskId={}", taskId, e);
            return transientError("查询暂时失败，请重试");
        }
    }

    // ------------------------------------------------------------ 任务取数

    /** 分页读取任务授权范围内的历史（会话/范围由任务恢复，不接受自选会话） */
    @PostMapping("/messages/query")
    public ResponseEntity<WebBaseResponse<Map<String, Object>>> queryMessages(
            @RequestBody Map<String, Object> body) {
        String authError = requireAiServiceToken();
        if (authError != null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError(authError));
        }
        String taskId = str(body.get("taskId"));
        AssistantTask task = taskId == null ? null : loadTask(taskId);
        if (task == null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError("任务不存在: " + taskId));
        }
        int limit = body.get("limit") instanceof Number n ? n.intValue() : 100;
        Long cursorTimeMs = body.get("cursorTimeMs") instanceof Number n ? n.longValue() : null;
        String cursorMsgId = str(body.get("cursorMsgId"));
        try {
            AssistantMessageReader.PageResult page =
                    messageReader.fetchPage(task, cursorTimeMs, cursorMsgId, limit);
            Map<String, Object> data = new HashMap<>();
            data.put("messages", page.messages);
            data.put("hasMore", page.hasMore);
            return ResponseEntity.ok(WebBaseResponse.returnResultSuccess(data));
        } catch (IllegalStateException e) {
            // 授权失效（退群/清空后越界等）：不可重试
            log.warn("助手取数授权失效 taskId={} msg={}", taskId, e.getMessage());
            return ResponseEntity.ok(WebBaseResponse.returnResultError(e.getMessage()));
        } catch (Exception e) {
            log.error("助手取数异常 taskId={}", taskId, e);
            return transientError("取数暂时失败，请重试");
        }
    }

    /** 按 msgId 读原文+相邻上下文（B 批问答工具 read_message_context 用） */
    @PostMapping("/messages/context")
    public ResponseEntity<WebBaseResponse<Map<String, Object>>> messageContext(
            @RequestBody Map<String, Object> body) {
        String authError = requireAiServiceToken();
        if (authError != null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError(authError));
        }
        String taskId = str(body.get("taskId"));
        AssistantTask task = taskId == null ? null : loadTask(taskId);
        if (task == null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError("任务不存在: " + taskId));
        }
        String msgId = str(body.get("msgId"));
        if (msgId == null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError("msgId 必填"));
        }
        int before = body.get("before") instanceof Number n ? n.intValue() : 2;
        int after = body.get("after") instanceof Number n ? n.intValue() : 2;
        try {
            return ResponseEntity.ok(WebBaseResponse.returnResultSuccess(
                    messageReader.readContext(task, msgId, before, after)));
        } catch (IllegalStateException e) {
            log.warn("助手读上下文授权失效 taskId={} msg={}", taskId, e.getMessage());
            return ResponseEntity.ok(WebBaseResponse.returnResultError(e.getMessage()));
        } catch (Exception e) {
            log.error("助手读上下文异常 taskId={}", taskId, e);
            return transientError("读取暂时失败，请重试");
        }
    }

    /** 按消息ID批量读原文（B 批问答：检索候选取原文，服务端复核授权） */
    @PostMapping("/messages/batch-get")
    public ResponseEntity<WebBaseResponse<Map<String, Object>>> batchGet(
            @RequestBody Map<String, Object> body) {
        String authError = requireAiServiceToken();
        if (authError != null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError(authError));
        }
        String taskId = str(body.get("taskId"));
        AssistantTask task = taskId == null ? null : loadTask(taskId);
        if (task == null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError("任务不存在: " + taskId));
        }
        if (!(body.get("msgIds") instanceof List<?> rawIds)) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError("msgIds 必填"));
        }
        try {
            var items = messageReader.readByMsgIds(task,
                    rawIds.stream().map(String::valueOf).toList());
            return ResponseEntity.ok(WebBaseResponse.returnResultSuccess(Map.of("messages", items)));
        } catch (IllegalStateException e) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError(e.getMessage()));
        } catch (Exception e) {
            log.error("助手批量取原文异常 taskId={}", taskId, e);
            return transientError("读取暂时失败，请重试");
        }
    }

    /** 任务边界内关键词检索（B 批问答关键词通道；绑定任务，不接受自选会话） */
    @PostMapping("/search")
    public ResponseEntity<WebBaseResponse<Map<String, Object>>> search(
            @RequestBody Map<String, Object> body) {
        String authError = requireAiServiceToken();
        if (authError != null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError(authError));
        }
        String taskId = str(body.get("taskId"));
        AssistantTask task = taskId == null ? null : loadTask(taskId);
        if (task == null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError("任务不存在: " + taskId));
        }
        String keyword = str(body.get("keyword"));
        int limit = body.get("limit") instanceof Number n ? n.intValue() : 10;
        try {
            var items = messageReader.keywordSearch(task, keyword, limit);
            return ResponseEntity.ok(WebBaseResponse.returnResultSuccess(Map.of("messages", items)));
        } catch (IllegalStateException e) {
            log.warn("助手检索授权失效 taskId={} msg={}", taskId, e.getMessage());
            return ResponseEntity.ok(WebBaseResponse.returnResultError(e.getMessage()));
        } catch (Exception e) {
            log.error("助手检索异常 taskId={}", taskId, e);
            return transientError("检索暂时失败，请重试");
        }
    }

    // ------------------------------------------------------------ 索引作业（B 批，Python 专用取数）

    /** 索引作业分页取数（绑定 indexJobId+授权；实时项现场复核撤回，回填按水位推进） */
    @PostMapping("/index/fetch")
    public ResponseEntity<WebBaseResponse<Map<String, Object>>> indexFetch(
            @RequestBody Map<String, Object> body) {
        String authError = requireAiServiceToken();
        if (authError != null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError(authError));
        }
        Long indexJobId = body.get("indexJobId") instanceof Number n ? n.longValue() : null;
        if (indexJobId == null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError("indexJobId 必填"));
        }
        Long cursorTimeMs = body.get("cursorTimeMs") instanceof Number n ? n.longValue() : null;
        String cursorMsgId = str(body.get("cursorMsgId"));
        int limit = body.get("limit") instanceof Number n ? n.intValue() : 100;
        try {
            return ResponseEntity.ok(WebBaseResponse.returnResultSuccess(
                    indexService.fetchIndexPage(indexJobId, cursorTimeMs, cursorMsgId, limit)));
        } catch (IllegalStateException e) {
            log.warn("索引取数被拒 jobId={} msg={}", indexJobId, e.getMessage());
            return ResponseEntity.ok(WebBaseResponse.returnResultError(e.getMessage()));
        } catch (Exception e) {
            log.error("索引取数异常 jobId={}", indexJobId, e);
            return transientError("取数暂时失败，请重试");
        }
    }

    /** 索引进度回报：推进授权水位、完成/失败作业 */
    @PostMapping("/index/progress")
    public ResponseEntity<WebBaseResponse<Boolean>> indexProgress(
            @RequestBody Map<String, Object> body) {
        String authError = requireAiServiceToken();
        if (authError != null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError(authError));
        }
        Long indexJobId = body.get("indexJobId") instanceof Number n ? n.longValue() : null;
        String status = str(body.get("status"));
        if (indexJobId == null || status == null) {
            return ResponseEntity.ok(WebBaseResponse.returnResultError("indexJobId/status 必填"));
        }
        Long watermarkTimeMs = body.get("watermarkTimeMs") instanceof Number n ? n.longValue() : null;
        String watermarkMsgId = str(body.get("watermarkMsgId"));
        Integer indexedCount = body.get("indexedCount") instanceof Number n ? n.intValue() : null;
        try {
            indexService.reportProgress(indexJobId, status, watermarkTimeMs, watermarkMsgId,
                    indexedCount, str(body.get("error")));
            return ResponseEntity.ok(WebBaseResponse.returnResultSuccess(true));
        } catch (Exception e) {
            log.error("索引进度回报异常 jobId={}", indexJobId, e);
            return ResponseEntity.ok(WebBaseResponse.returnResultError("进度回报失败"));
        }
    }

    /** Python 完成/失败回调 */
    @PostMapping("/callback/{taskId}")
    public WebBaseResponse<Boolean> callback(@PathVariable("taskId") String taskId,
                                             @RequestBody JsonNode body) {
        String authError = requireAiServiceToken();
        if (authError != null) {
            return WebBaseResponse.returnResultError(authError);
        }
        return assistantTaskService.handleCallback(taskId, body);
    }

    // ------------------------------------------------------------ 工具

    /** 瞬时故障：503，Python 侧映射为可重试 INTERNAL_ERROR（不再压扁成授权失效终态） */
    private <T> ResponseEntity<WebBaseResponse<T>> transientError(String message) {
        return ResponseEntity.status(503).body(WebBaseResponse.returnResultError(message));
    }

    private String requireAiServiceToken() {
        String expected = aiConfig.getServiceToken();
        if (expected == null || expected.isBlank()) {
            return null; // 未配置：fail-open，仅限本地开发（与 InternalAuthFilter 行为一致）
        }
        String presented = currentRequestHeader("x-ai-service-token");
        if (presented == null || !constantTimeEquals(expected, presented)) {
            return "AI服务密钥校验失败";
        }
        return null;
    }

    private AssistantTask loadTask(String taskId) {
        try {
            return taskMapper.selectById(Long.parseLong(taskId));
        } catch (NumberFormatException e) {
            return null;
        }
    }

    private static String str(Object o) {
        return o == null ? null : String.valueOf(o);
    }

    private static String currentRequestHeader(String name) {
        jakarta.servlet.http.HttpServletRequest request = currentRequest();
        return request == null ? null : request.getHeader(name);
    }

    private static jakarta.servlet.http.HttpServletRequest currentRequest() {
        try {
            var attrs = org.springframework.web.context.request.RequestContextHolder
                    .currentRequestAttributes();
            return ((jakarta.servlet.http.HttpServletRequest) ((org.springframework.web.context.request.ServletRequestAttributes) attrs)
                    .getRequest());
        } catch (Exception e) {
            return null;
        }
    }

    /** 常量时间比较（防时序侧信道），与 InternalAuthFilter 同范式 */
    private static boolean constantTimeEquals(String a, String b) {
        return MessageDigest.isEqual(
                a.getBytes(StandardCharsets.UTF_8), b.getBytes(StandardCharsets.UTF_8));
    }

    /**
     * 个人数据工具仅限个人任务（P1 安全收口，独立复核 2026-10-08）：
     * 群公开任务（GROUP_PUBLIC）的回答会发布到群里，好友/最近联系人/朋友圈
     * 等仅本人数据不得进入群公开回答。服务端权威拒绝，不依赖模型提示词。
     */
    private String rejectGroupPublicProfile(AssistantTask task) {
        if (task != null && AssistantTask.CHAT_MODE_GROUP_PUBLIC.equals(task.getMode())) {
            return "个人数据工具不适用于群公开任务";
        }
        return null;
    }
}
