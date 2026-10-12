package com.xzll.connect.config;

import com.xzll.common.grpc.GrpcInternalAuth;
import io.grpc.Metadata;
import io.grpc.ServerCall;
import io.grpc.ServerCallHandler;
import io.grpc.ServerInterceptor;
import io.grpc.Status;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * SEC-18 F3 gRPC 服务端共享密钥拦截器单测：
 * 密钥未配置（空）/缺失/不匹配 → UNAUTHENTICATED（fail-closed）；匹配 → 放行。
 */
class InternalAuthServerInterceptorTest {

    private static final String KEY = "test-secret-key";

    private ServerCall<String, String> call;
    @SuppressWarnings("unchecked")
    private final ServerCall.Listener<String> listener = new ServerCall.Listener<String>() {
    };
    @SuppressWarnings("unchecked")
    private ServerCallHandler<String, String> next;

    @BeforeEach
    @SuppressWarnings("unchecked")
    void setUp() {
        call = mock(ServerCall.class);
        next = mock(ServerCallHandler.class);
        when(next.startCall(any(), any())).thenReturn(listener);
    }

    private Metadata metadataWith(String value) {
        Metadata md = new Metadata();
        if (value != null) {
            md.put(GrpcInternalAuth.INTERNAL_KEY, value);
        }
        return md;
    }

    /** 密钥匹配 → 放行 */
    @Test
    void sec18f3_matchingKeyPassesThrough() {
        ServerInterceptor interceptor = new InternalAuthServerInterceptor(() -> KEY);

        ServerCall.Listener<String> result =
                interceptor.interceptCall(call, metadataWith(KEY), next);

        assertEquals(listener, result);
        verify(call, never()).close(any(), any());
    }

    /** 密钥缺失 → UNAUTHENTICATED */
    @Test
    void sec18f3_missingKeyRejected() {
        ServerInterceptor interceptor = new InternalAuthServerInterceptor(() -> KEY);

        interceptor.interceptCall(call, metadataWith(null), next);

        verifyReject(call);
        verify(next, never()).startCall(any(), any());
    }

    /** 密钥不匹配 → UNAUTHENTICATED */
    @Test
    void sec18f3_wrongKeyRejected() {
        ServerInterceptor interceptor = new InternalAuthServerInterceptor(() -> KEY);

        interceptor.interceptCall(call, metadataWith("wrong-key"), next);

        verifyReject(call);
        verify(next, never()).startCall(any(), any());
    }

    /** 服务端密钥未配置（空）→ 一律拒绝（fail-closed，防裸奔部署） */
    @Test
    void sec18f3_unconfiguredKeyFailsClosed() {
        ServerInterceptor interceptor = new InternalAuthServerInterceptor(() -> "");

        interceptor.interceptCall(call, metadataWith(KEY), next);
        verifyReject(call);
        verify(next, never()).startCall(any(), any());

        interceptor.interceptCall(call, metadataWith(null), next);
        verify(next, never()).startCall(any(), any());
    }

    /** 按 Status code 验证拒绝（实现带 description，只断言 UNAUTHENTICATED） */
    private void verifyReject(ServerCall<String, String> call) {
        verify(call).close(org.mockito.ArgumentMatchers.argThat(
                st -> st != null && st.getCode() == Status.Code.UNAUTHENTICATED), any(Metadata.class));
    }

    /** metadata 键名为 x-internal-key（协议契约） */
    @Test
    void sec18f3_metadataKeyNameIsInternalKey() {
        assertEquals("x-internal-key", GrpcInternalAuth.INTERNAL_KEY.name());
        assertNull(new Metadata().get(GrpcInternalAuth.INTERNAL_KEY));
    }
}
