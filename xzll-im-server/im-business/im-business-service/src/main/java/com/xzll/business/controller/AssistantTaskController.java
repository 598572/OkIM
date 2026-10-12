package com.xzll.business.controller;

import com.xzll.business.dto.request.AssistantTaskCreateDTO;
import com.xzll.business.dto.response.AssistantTaskVO;
import com.xzll.business.entity.mysql.AssistantTask;
import com.xzll.business.mapper.AssistantTaskMapper;
import com.xzll.business.service.AssistantSseHub;
import com.xzll.business.service.AssistantTaskService;
import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter;

/**
 * IM消息助手任务接口（客户端经网关访问，身份取 X-User-Id）。
 * 创建/查询/取消/订阅个人事件流。结果仅发起人本人可见（A 批个人面板）。
 */
@Slf4j
@RestController
@RequestMapping("/api/assistant/task")
@CrossOrigin
public class AssistantTaskController extends BaseController {

    @Resource
    private AssistantTaskService assistantTaskService;

    @Resource
    private AssistantTaskMapper taskMapper;

    @Resource
    private AssistantSseHub sseHub;

    @Resource
    private com.xzll.business.service.AssistantTodoService assistantTodoService;

    @Resource
    private com.xzll.business.service.AssistantGroupService assistantGroupService;

    // ==================== 群助手（D 批） ====================

    /** 群主/管理员启用群助手 */
    @PostMapping("/group/{groupId}/enable")
    public WebBaseResponse<Object> enableGroup(@PathVariable("groupId") String groupId) {
        String userId = getCurrentUserIdWithValidation();
        return assistantGroupService.enable(userId, groupId);
    }

    /** 群主/管理员停用群助手 */
    @PostMapping("/group/{groupId}/disable")
    public WebBaseResponse<Object> disableGroup(@PathVariable("groupId") String groupId) {
        String userId = getCurrentUserIdWithValidation();
        return assistantGroupService.disable(userId, groupId);
    }

    /** 查询群助手状态 */
    @GetMapping("/group/{groupId}/status")
    public WebBaseResponse<Object> groupStatus(@PathVariable("groupId") String groupId) {
        return assistantGroupService.status(groupId);
    }

    /** 创建任务（A 批：SUMMARY） */
    @PostMapping
    public WebBaseResponse<AssistantTaskVO> createTask(@RequestBody AssistantTaskCreateDTO dto) {
        String userId = getCurrentUserIdWithValidation();
        return assistantTaskService.createTask(userId, dto);
    }

    /** 查询任务（仅发起人） */
    @GetMapping("/{taskId}")
    public WebBaseResponse<AssistantTaskVO> getTask(@PathVariable("taskId") String taskId) {
        String userId = getCurrentUserIdWithValidation();
        return assistantTaskService.getTask(userId, taskId);
    }

    /**
     * 本人助手历史（E-UX）：面板打开即铺出之前成功的问答与总结。
     * 只返回本人任务（服务端过滤），chatId 可选缩小到当前会话。
     */
    @GetMapping("/history")
    public WebBaseResponse<java.util.List<AssistantTaskVO>> history(
            @RequestParam(value = "chatId", required = false) String chatId,
            @RequestParam(value = "limit", required = false) Integer limit) {
        String userId = getCurrentUserIdWithValidation();
        return assistantTaskService.history(userId, chatId, limit);
    }

    /** 取消任务（仅发起人） */
    @PostMapping("/{taskId}/cancel")
    public WebBaseResponse<AssistantTaskVO> cancelTask(@PathVariable("taskId") String taskId) {
        String userId = getCurrentUserIdWithValidation();
        return assistantTaskService.cancelTask(userId, taskId);
    }

    /**
     * 订阅个人事件流（SSE）。
     * 群公开结果可见不等于他人可订阅发起人的私有事件：先校验任务归属。
     */
    @GetMapping(value = "/{taskId}/events", produces = "text/event-stream")
    public SseEmitter subscribeEvents(@PathVariable("taskId") String taskId) {
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            SseEmitter emitter = new SseEmitter(0L);
            emitter.completeWithError(new IllegalStateException("用户未登录或token无效"));
            return emitter;
        }
        AssistantTask task = parseTaskId(taskId) == null ? null
                : taskMapper.selectById(parseTaskId(taskId));
        if (task == null || !task.getUserId().equals(userId)) {
            SseEmitter emitter = new SseEmitter(0L);
            emitter.completeWithError(new IllegalStateException("任务不存在"));
            return emitter;
        }
        return sseHub.subscribe(task);
    }

    private static Long parseTaskId(String taskId) {
        try {
            return Long.parseLong(taskId);
        } catch (NumberFormatException e) {
            return null;
        }
    }

    // ==================== 个人待办（C 批） ====================

    /** 确认保存候选（幂等；仅本人任务中的候选） */
    @PostMapping("/todo/confirm")
    public WebBaseResponse<Object> confirmTodo(@RequestBody com.fasterxml.jackson.databind.JsonNode body) {
        String userId = getCurrentUserIdWithValidation();
        return assistantTodoService.confirm(userId, body);
    }

    /** 查询个人待办列表（仅本人） */
    @GetMapping("/todo/list")
    public WebBaseResponse<Object> listTodos(
            @RequestParam(value = "status", required = false) String status) {
        String userId = getCurrentUserIdWithValidation();
        return assistantTodoService.list(userId, status);
    }

    /**
     * 待办状态变更/编辑（M1-c，仅本人）。
     * action: DONE=完成 / CANCELLED=忽略 / REOPEN=撤销回待办 / EDIT=编辑事项文本。
     */
    @PostMapping("/todo/update")
    public WebBaseResponse<Object> updateTodo(@RequestBody com.fasterxml.jackson.databind.JsonNode body) {
        String userId = getCurrentUserIdWithValidation();
        return assistantTodoService.update(userId, body);
    }
}
