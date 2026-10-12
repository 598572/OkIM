package com.xzll.business.controller;

import com.xzll.business.config.nacos.LiveKitConfig;
import com.xzll.common.pojo.base.WebBaseResponse;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.Mockito;
import org.springframework.mock.web.MockHttpServletRequest;
import org.springframework.web.context.request.RequestContextHolder;
import org.springframework.web.context.request.ServletRequestAttributes;

import java.nio.charset.StandardCharsets;
import java.util.Base64;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.Mockito.when;

/**
 * SEC-11 F2 LiveKit 铸造身份收敛单测：
 * token 的 sub 一律为网关认证身份，userId 参数仅作断言（不等即拒绝）；
 * roomName 限定格式白名单，防任意房间注入。
 */
class LiveKitControllerTest {

    private LiveKitController controller;
    private LiveKitConfig liveKitConfig;

    @BeforeEach
    void setUp() {
        controller = new LiveKitController();
        liveKitConfig = Mockito.mock(LiveKitConfig.class);
        when(liveKitConfig.getApiKey()).thenReturn("test-api-key");
        when(liveKitConfig.getApiSecret()).thenReturn("test-api-secret-0123456789abcdef");
        when(liveKitConfig.getWsUrl()).thenReturn("wss://livekit.example");
        org.springframework.test.util.ReflectionTestUtils.setField(controller, "liveKitConfig", liveKitConfig);
        setCurrentUser("111");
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

    private String jwtSubject(String token) {
        String[] parts = token.split("\\.");
        String payload = new String(Base64.getUrlDecoder().decode(parts[1]), StandardCharsets.UTF_8);
        int subIdx = payload.indexOf("\"sub\":\"");
        int start = subIdx + "\"sub\":\"".length();
        return payload.substring(start, payload.indexOf('"', start));
    }

    /** A(111) 冒用 userId=222 铸造 → 拒绝 */
    @Test
    void sec11f2_forgeOtherUserIdRejected() {
        WebBaseResponse<?> resp = controller.getToken("room-abc", "222");

        assertNotEquals(1, resp.getCode());
    }

    /** 本人铸造 → 成功且 sub=本人（而非参数） */
    @Test
    void sec11f2_selfMintSucceedsWithBoundSubject() {
        WebBaseResponse<?> resp = controller.getToken("room-abc", "111");

        assertEquals(1, resp.getCode());
        String token = ((LiveKitController.LiveKitTokenVO) resp.getData()).getToken();
        assertEquals("111", jwtSubject(token));
    }

    /** 未登录（无 X-User-Id 头）→ 拒绝 */
    @Test
    void sec11f2_anonymousRejected() {
        RequestContextHolder.resetRequestAttributes();
        MockHttpServletRequest anonymous = new MockHttpServletRequest();
        RequestContextHolder.setRequestAttributes(new ServletRequestAttributes(anonymous));

        WebBaseResponse<?> resp = controller.getToken("room-abc", "111");

        assertNotEquals(1, resp.getCode());
    }

    /** roomName 注入字符 → 拒绝 */
    @Test
    void sec11f2_malformedRoomNameRejected() {
        assertTrue(controller.getToken("room;drop", "111").getCode() != 1);
        assertTrue(controller.getToken("", "111").getCode() != 1);
    }

    /** 合法 roomName（字母数字-_，≤128）→ 正常 */
    @Test
    void sec11f2_validRoomNameAccepted() {
        WebBaseResponse<?> resp = controller.getToken("call_222-111", "111");

        assertEquals(1, resp.getCode());
    }
}
