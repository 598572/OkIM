package com.xzll.business.controller;

import com.xzll.business.service.ChatListService;
import com.xzll.business.service.ImChatService;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * ImChatController MockMvc 测试
 *
 * 目的：钉死 HTTP 契约 POST /api/chat/delete（删除会话，服务端持久化）。
 * 删除会话的持久化效果由 ChatListService.deleteChatMetadata 清空 Redis
 * chat:list:{userId} 下对应 chatId 的 meta/unread/clear_ts 三个字段实现。
 *
 * 参考 MessageForwardControllerWebMvcTest：standaloneSetup（不加载 Spring 上下文），
 * 覆写 getCurrentUserIdWithValidation() 模拟网关注入的 userId（token 鉴权，防 IDOR）。
 */
class ImChatControllerWebMvcTest {

    private MockMvc mockMvc;
    private ChatListService chatListService;
    private ImChatService imChatService;

    @BeforeEach
    void setUp() {
        chatListService = mock(ChatListService.class);
        imChatService = mock(ImChatService.class);
        mockMvc = buildMockMvc("100");
    }

    private MockMvc buildMockMvc(String currentUserId) {
        ImChatController controller = new ImChatController() {
            @Override
            protected String getCurrentUserIdWithValidation() {
                return currentUserId;
            }
        };
        org.springframework.test.util.ReflectionTestUtils.setField(controller, "chatListService", chatListService);
        org.springframework.test.util.ReflectionTestUtils.setField(controller, "imChatService", imChatService);
        return MockMvcBuilders.standaloneSetup(controller).build();
    }

    /** 删除会话成功：调用 deleteChatMetadata 清 Redis，返回 code=1 */
    @Test
    void delete_conversation_success_callsDeleteChatMetadata() throws Exception {
        mockMvc.perform(post("/api/chat/delete")
                        .header("X-User-Id", "100")
                        .contentType("application/json")
                        .content("{\"chatId\":\"100-2-group-1\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.code").value(1));

        verify(chatListService).deleteChatMetadata(eq("100"), eq("100-2-group-1"));
    }

    /** chatId 缺失：返回错误码，不触碰 service */
    @Test
    void delete_conversation_missingChatId_returnsError() throws Exception {
        mockMvc.perform(post("/api/chat/delete")
                        .header("X-User-Id", "100")
                        .contentType("application/json")
                        .content("{}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.code").value(-200));

        verify(chatListService, never()).deleteChatMetadata(any(), any());
    }

    /** 未登录（userId 为空）：返回错误码，不触碰 service */
    @Test
    void delete_conversation_userNotLoggedIn_returnsError() throws Exception {
        mockMvc = buildMockMvc(null);

        mockMvc.perform(post("/api/chat/delete")
                        .contentType("application/json")
                        .content("{\"chatId\":\"100-2-group-1\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.code").value(-200));

        verify(chatListService, never()).deleteChatMetadata(any(), any());
    }
}
