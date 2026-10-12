package com.xzll.business.controller;

import com.xzll.business.service.MessageForwardService;
import com.xzll.business.service.GroupForwardService;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * MessageForwardController MockMvc 测试
 *
 * 目的：钉死 HTTP 契约 POST /api/message/forward。
 * - body: { msgId, targetChatId, chatType }
 * - header: X-User-Id（网关已解析好的 userId，参考 UserContextUtils）
 * - 成功返回: code=1, data=新msgId
 *
 * 用 standaloneSetup（MockMvc 但不加载 Spring 上下文）：本模块依赖 Mongo/gRPC/Nacos/ES，
 * 全量 @WebMvcTest 会因上下文加载失败而偏离"断言失败"的红。standaloneSetup 同样基于 MockMvc，
 * 能精准钉住路由 + 序列化 + 调用 service 的契约。
 */
class MessageForwardControllerWebMvcTest {

    private MockMvc mockMvc;
    private MessageForwardService messageForwardService;
    private GroupForwardService groupForwardService;

    @BeforeEach
    void setUp() {
        messageForwardService = mock(MessageForwardService.class);
        groupForwardService = mock(GroupForwardService.class);
        // 覆写 getCurrentUserIdWithValidation() 模拟网关注入的 userId
        MessageForwardController controller = new MessageForwardController() {
            @Override
            protected String getCurrentUserIdWithValidation() {
                return "100";
            }
        };
        org.springframework.test.util.ReflectionTestUtils.setField(controller, "messageForwardService", messageForwardService);
        org.springframework.test.util.ReflectionTestUtils.setField(controller, "groupForwardService", groupForwardService);
        mockMvc = MockMvcBuilders.standaloneSetup(controller).build();
    }

    @Test
    void forward_returnsSuccessAndNewMsgId() throws Exception {
        when(messageForwardService.forwardMessage(eq("11111"), eq("100-1-100-200"), eq(1), eq("100")))
                .thenReturn("99999");

        mockMvc.perform(post("/api/message/forward")
                        .header("X-User-Id", "100")
                        .contentType("application/json")
                        .content("{\"msgId\":11111,\"targetChatId\":\"100-1-100-200\",\"chatType\":1}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.code").value(1))
                .andExpect(jsonPath("$.data").value("99999"));
    }

    /** msgId 也可以以字符串形式传入（Jackson 兼容） */
    @Test
    void forward_acceptsStringMsgId() throws Exception {
        when(messageForwardService.forwardMessage(eq("11111"), eq("100-1-100-200"), eq(1), eq("100")))
                .thenReturn("99999");

        mockMvc.perform(post("/api/message/forward")
                        .header("X-User-Id", "100")
                        .contentType("application/json")
                        .content("{\"msgId\":\"11111\",\"targetChatId\":\"100-1-100-200\",\"chatType\":1}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.code").value(1))
                .andExpect(jsonPath("$.data").value("99999"));
    }

    /** 19 位雪花 ID 以 JSON number 传入 → Long 精确接收，不能变 double 科学计数法（精度回归） */
    @Test
    void forward_acceptsHugeSnowflakeMsgIdWithoutPrecisionLoss() throws Exception {
        when(messageForwardService.forwardMessage(
                        eq("2087012116957847558"), eq("100-1-100-200"), eq(1), eq("100")))
                .thenReturn("99999");

        mockMvc.perform(post("/api/message/forward")
                        .header("X-User-Id", "100")
                        .contentType("application/json")
                        .content("{\"msgId\":2087012116957847558,\"targetChatId\":\"100-1-100-200\",\"chatType\":1}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.code").value(1))
                .andExpect(jsonPath("$.data").value("99999"));
    }

    /** 未登录（userId 为空）→ 返回错误码 */
    @Test
    void forward_userNotLoggedIn_returnsError() throws Exception {
        MessageForwardController controller = new MessageForwardController() {
            @Override
            protected String getCurrentUserIdWithValidation() {
                return null;
            }
        };
        org.springframework.test.util.ReflectionTestUtils.setField(controller, "messageForwardService", messageForwardService);
        org.springframework.test.util.ReflectionTestUtils.setField(controller, "groupForwardService", groupForwardService);
        mockMvc = MockMvcBuilders.standaloneSetup(controller).build();

        mockMvc.perform(post("/api/message/forward")
                        .contentType("application/json")
                        .content("{\"msgId\":11111,\"targetChatId\":\"100-1-100-200\",\"chatType\":1}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.code").value(-200));
    }

    /** 群聊目标（chatType=2）→ 走 GroupForwardService（GROUP_SEND_MSG MQ 通路） */
    @Test
    void forward_chatType2_routesToGroupForwardService() throws Exception {
        when(groupForwardService.forwardToGroup(eq("11111"), eq("100-2-g1"), eq("100")))
                .thenReturn("88888");

        mockMvc.perform(post("/api/message/forward")
                        .header("X-User-Id", "100")
                        .contentType("application/json")
                        .content("{\"msgId\":11111,\"targetChatId\":\"100-2-g1\",\"chatType\":2}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.code").value(1))
                .andExpect(jsonPath("$.data").value("88888"));
    }
}
