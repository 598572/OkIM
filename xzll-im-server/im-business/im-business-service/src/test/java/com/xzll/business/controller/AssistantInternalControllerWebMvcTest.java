package com.xzll.business.controller;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.xzll.business.config.nacos.AssistantAiConfig;
import com.xzll.business.entity.mysql.AssistantTask;
import com.xzll.business.mapper.AssistantTaskMapper;
import com.xzll.business.service.AssistantMessageReader;
import com.xzll.business.service.AssistantTaskService;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

import java.util.HashMap;
import java.util.List;
import java.util.Map;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * 助手内部接口 MockMvc 测试（钉 HTTP 契约 + 双密钥纪律）。
 *
 * - x-ai-service-token 缺失/不匹配：业务码非 1；
 * - messages/query：任务不存在拒绝；正常返回 messages/hasMore；
 * - callback/{taskId}：透传任务服务。
 */
class AssistantInternalControllerWebMvcTest {

    private static final ObjectMapper MAPPER = new ObjectMapper();
    private static final String TOKEN = "svc-secret";

    private MockMvc mockMvc;
    private AssistantTaskMapper taskMapper;
    private AssistantMessageReader messageReader;
    private AssistantTaskService assistantTaskService;
    private AssistantInternalController controller;

    @BeforeEach
    void setUp() {
        taskMapper = mock(AssistantTaskMapper.class);
        messageReader = mock(AssistantMessageReader.class);
        assistantTaskService = mock(AssistantTaskService.class);
        controller = new AssistantInternalController();
        AssistantAiConfig config = new AssistantAiConfig();
        config.setServiceToken(TOKEN);
        org.springframework.test.util.ReflectionTestUtils.setField(controller, "taskMapper", taskMapper);
        org.springframework.test.util.ReflectionTestUtils.setField(controller, "messageReader", messageReader);
        org.springframework.test.util.ReflectionTestUtils.setField(controller, "assistantTaskService", assistantTaskService);
        org.springframework.test.util.ReflectionTestUtils.setField(controller, "aiConfig", config);
        mockMvc = MockMvcBuilders.standaloneSetup(controller).build();
    }

    private AssistantTask task() {
        AssistantTask task = new AssistantTask();
        task.setId(123L);
        task.setUserId("100");
        task.setChatId("100-2-9");
        task.setChatType(AssistantTask.CHAT_TYPE_GROUP);
        task.setRangeStartMs(1000L);
        task.setRangeEndMs(2000L);
        task.setStatus(AssistantTask.STATUS_RUNNING);
        return task;
    }

    @Test
    void callback_withoutTokenRejected() throws Exception {
        mockMvc.perform(post("/api/assistant/internal/callback/123")
                        .contentType("application/json")
                        .content("{\"status\":\"SUCCEEDED\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.code").value(-200));
    }

    @Test
    void callback_withWrongTokenRejected() throws Exception {
        mockMvc.perform(post("/api/assistant/internal/callback/123")
                        .header("x-ai-service-token", "wrong")
                        .contentType("application/json")
                        .content("{\"status\":\"SUCCEEDED\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.code").value(-200));
    }

    @Test
    void callback_withCorrectTokenAccepted() throws Exception {
        when(assistantTaskService.handleCallback(eq("123"), any()))
                .thenReturn(com.xzll.common.pojo.base.WebBaseResponse.returnResultSuccess(true));
        mockMvc.perform(post("/api/assistant/internal/callback/123")
                        .header("x-ai-service-token", TOKEN)
                        .contentType("application/json")
                        .content("{\"status\":\"SUCCEEDED\",\"generation\":1,\"result\":{}}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.code").value(1));
    }

    @Test
    void messagesQuery_missingTaskRejected() throws Exception {
        when(taskMapper.selectById(123L)).thenReturn(null);
        mockMvc.perform(post("/api/assistant/internal/messages/query")
                        .header("x-ai-service-token", TOKEN)
                        .contentType("application/json")
                        .content("{\"taskId\":\"123\",\"limit\":50}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.code").value(-200));
    }

    @Test
    void messagesQuery_returnsPagedMessages() throws Exception {
        when(taskMapper.selectById(123L)).thenReturn(task());
        Map<String, Object> msg = new HashMap<>();
        msg.put("msgId", "42");
        msg.put("msgContent", "周六出发");
        msg.put("msgFormat", 1);
        when(messageReader.fetchPage(any(), isNull(), isNull(), eq(50)))
                .thenReturn(new AssistantMessageReader.PageResult(List.of(msg), true));

        mockMvc.perform(post("/api/assistant/internal/messages/query")
                        .header("x-ai-service-token", TOKEN)
                        .contentType("application/json")
                        .content("{\"taskId\":\"123\",\"limit\":50}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.code").value(1))
                .andExpect(jsonPath("$.data.messages[0].msgId").value("42"))
                .andExpect(jsonPath("$.data.hasMore").value(true));
    }

    @Test
    void messagesQuery_withoutTokenRejected() throws Exception {
        mockMvc.perform(post("/api/assistant/internal/messages/query")
                        .contentType("application/json")
                        .content("{\"taskId\":\"123\",\"limit\":50}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.code").value(-200));
    }
}
