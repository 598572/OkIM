package com.xzll.social.config;

import feign.RequestTemplate;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.test.util.ReflectionTestUtils;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;

/**
 * SEC-24 走查12项#1（P0 朋友圈只见自己）回归：
 * Feign 拦截器必须携带 x-internal-key，否则 im-business InternalAuthFilter
 * 一律 401 → FriendQueryService fail-closed 空好友集 → feed 只剩本人帖。
 */
class FeignConfigTest {

    private static final String HEADER =
            com.xzll.common.web.InternalAuthFilter.INTERNAL_KEY_HEADER;

    private FeignConfig config;

    @BeforeEach
    void setUp() {
        config = new FeignConfig();
    }

    @Test
    void interceptor_addsInternalKeyHeader_whenConfigured() {
        ReflectionTestUtils.setField(config, "internalKey", "test-key-123");
        RequestTemplate template = new RequestTemplate();
        config.userContextRequestInterceptor().apply(template);
        assertEquals("test-key-123", template.headers().get(HEADER).iterator().next());
    }

    @Test
    void interceptor_omitsHeader_whenKeyMissing() {
        ReflectionTestUtils.setField(config, "internalKey", "");
        RequestTemplate template = new RequestTemplate();
        config.userContextRequestInterceptor().apply(template);
        assertNull(template.headers().get(HEADER));
    }
}
