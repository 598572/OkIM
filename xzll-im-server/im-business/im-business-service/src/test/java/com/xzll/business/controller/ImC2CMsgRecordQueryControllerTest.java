package com.xzll.business.controller;

import com.xzll.business.entity.es.ImC2CMsgRecordES;
import com.xzll.business.service.MessageQueryRouter;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.data.domain.Page;
import org.springframework.mock.web.MockHttpServletRequest;
import org.springframework.web.context.request.RequestContextHolder;
import org.springframework.web.context.request.ServletRequestAttributes;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * SEC-11 F1 C01 消息九端点归属校验单测：
 * 查询必须限定"当前用户为会话参与方"——A 不可读 B↔C 消息。
 * 纯 Mockito + MockHttpServletRequest（X-User-Id 头），不起 Spring 上下文。
 */
class ImC2CMsgRecordQueryControllerTest {

    private static final String ME = "111";      // 当前登录用户 A
    private static final String B_C_CHAT_ID = "200-1-222-333"; // B↔C 会话（A 非参与方）
    private static final String MY_CHAT_ID = "200-1-111-222";  // A↔B 会话（A 参与方）

    private ImC2CMsgRecordQueryController controller;
    private MessageQueryRouter queryRouter;

    @BeforeEach
    void setUp() {
        queryRouter = mock(MessageQueryRouter.class);
        controller = new ImC2CMsgRecordQueryController(queryRouter);
        setCurrentUser(ME);
    }

    @AfterEach
    void tearDown() {
        RequestContextHolder.resetRequestAttributes();
    }

    private void setCurrentUser(String userId) {
        MockHttpServletRequest request = new MockHttpServletRequest();
        request.addHeader("X-User-Id", userId);
        RequestContextHolder.setRequestAttributes(new ServletRequestAttributes(request));
    }

    /** A 查 B↔C 会话 → 空结果且不触达查询层 */
    @Test
    void sec11f1_nonParticipantChatQueryReturnsEmpty() {
        Page<ImC2CMsgRecordES> result = controller.findByChatId(B_C_CHAT_ID, 0, 20);

        assertTrue(result.isEmpty());
        verify(queryRouter, never()).findByChatId(anyString(), anyInt(), anyInt());
    }

    /** A 查自己参与的会话 → 正常（回归守卫） */
    @Test
    void sec11f1_participantChatQueryPassesThrough() {
        when(queryRouter.findByChatId(eq(MY_CHAT_ID), anyInt(), anyInt()))
                .thenReturn(Page.empty());

        Page<ImC2CMsgRecordES> result = controller.findByChatId(MY_CHAT_ID, 0, 20);

        verify(queryRouter).findByChatId(MY_CHAT_ID, 0, 20);
        assertEquals(0, result.getTotalElements());
    }

    /** A 查 from=B 的消息（A 非发送者）→ 空结果 */
    @Test
    void sec11f1_fromQueryRestrictedToSelf() {
        Page<ImC2CMsgRecordES> result = controller.findByFromUserId("222", 0, 20);

        assertTrue(result.isEmpty());
        verify(queryRouter, never()).findByFromUserId(anyString(), anyInt(), anyInt());
    }

    /** A 查 to=自己 → 正常（回归守卫） */
    @Test
    void sec11f1_toQuerySelfAllowed() {
        when(queryRouter.findByToUserId(eq(ME), anyInt(), anyInt())).thenReturn(Page.empty());

        controller.findByToUserId(ME, 0, 20);

        verify(queryRouter).findByToUserId(ME, 0, 20);
    }

    /** 全文搜索：参与者谓词必须传入查询层（防止任意内容跨用户检索） */
    @Test
    void sec11f1_contentSearchScopedToParticipant() {
        when(queryRouter.searchByContent(anyString(), anyString(), anyInt(), anyInt()))
                .thenReturn(Page.empty());

        controller.searchByContent("密码", 0, 20);

        verify(queryRouter).searchByContent("密码", ME, 0, 20);
    }

    /** chatId+内容搜索：非参与方 → 空结果 */
    @Test
    void sec11f1_chatContentSearchNonParticipantRejected() {
        Page<ImC2CMsgRecordES> result = controller.searchByChatIdAndContent(B_C_CHAT_ID, "x", 0, 20);

        assertTrue(result.isEmpty());
        verify(queryRouter, never()).searchByChatIdAndContent(anyString(), anyString(), anyInt(), anyInt());
    }

    /** 时间范围/状态搜索：非参与方 → 空结果 */
    @Test
    void sec11f1_timeRangeAndStatusNonParticipantRejected() {
        assertTrue(controller.findByTimeRange(B_C_CHAT_ID, null, null, 0, 20).isEmpty());
        assertTrue(controller.findByMsgStatus(B_C_CHAT_ID, 1, 0, 20).isEmpty());
        verify(queryRouter, never()).findByTimeRange(anyString(), any(), any(), anyInt(), anyInt());
        verify(queryRouter, never()).findByMsgStatus(anyString(), any(), anyInt(), anyInt());
    }

    /** 复合查询：带 B↔C chatId → 空结果；不带 chatId → 参与者谓词传入查询层 */
    @Test
    void sec11f1_complexSearchGuardedAndScoped() {
        assertTrue(controller.complexSearch(
                B_C_CHAT_ID, null, null, null, null, null, null, 0, 20).isEmpty());
        verify(queryRouter, never()).complexSearch(anyString(), anyString(), anyString(),
                anyString(), any(), any(), any(), anyString(), anyInt(), anyInt());

        controller.complexSearch(null, null, null, "secret", null, null, null, 0, 20);
        verify(queryRouter).complexSearch(eq(null), eq(null), eq(null), eq("secret"),
                eq(null), eq(null), eq(null), eq(ME), eq(0), eq(20));
    }

    /** 身份缺失（直连无 X-User-Id 头）→ fail-closed 空结果 */
    @Test
    void sec11f1_missingIdentityFailsClosed() {
        RequestContextHolder.resetRequestAttributes();
        MockHttpServletRequest anonymous = new MockHttpServletRequest();
        RequestContextHolder.setRequestAttributes(new ServletRequestAttributes(anonymous));

        Page<ImC2CMsgRecordES> result = controller.findByChatId(MY_CHAT_ID, 0, 20);

        assertTrue(result.isEmpty());
        verify(queryRouter, never()).findByChatId(anyString(), anyInt(), anyInt());
    }

    /** datasource：仅数据源类型字符串（无对象数据，保留原契约） */
    @Test
    void sec11f1_dataSourceEndpointUnchanged() {
        when(queryRouter.getCurrentDataSource()).thenReturn("MongoDB");

        String result = controller.getCurrentDataSource();

        assertEquals("当前数据源: MongoDB", result);
    }

    /** chatId 兼容：群聊 3 段格式不适用单聊查询控制器——按参与者解析失败→空（防 4 段旧群聊误判，群聊查询走群控制器） */
    @Test
    void sec11f1_groupStyleChatIdNotAuthorizedForC2CQuery() {
        Page<ImC2CMsgRecordES> result = controller.findByChatId("200-2-888", 0, 20);

        assertTrue(result.isEmpty());
        verify(queryRouter, never()).findByChatId(anyString(), anyInt(), anyInt());
    }
}
