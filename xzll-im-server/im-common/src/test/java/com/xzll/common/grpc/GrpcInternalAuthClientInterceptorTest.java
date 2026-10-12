package com.xzll.common.grpc;

import io.grpc.ClientCall;
import io.grpc.ClientInterceptor;
import io.grpc.Metadata;
import io.grpc.MethodDescriptor;
import io.grpc.Channel;
import io.grpc.CallOptions;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * SEC-18 F3 gRPC 客户端拦截器单测：跨节点中继调用自动注入 x-internal-key。
 */
class GrpcInternalAuthClientInterceptorTest {

    @SuppressWarnings("unchecked")
    @Test
    void sec18f3_clientInterceptorInjectsKey() {
        @SuppressWarnings("unchecked")
        ClientCall<String, String> underlyingCall = mock(ClientCall.class);
        Channel channel = mock(Channel.class);
        when(channel.newCall(any(MethodDescriptor.class), any(CallOptions.class))).thenReturn(underlyingCall);

        ClientInterceptor interceptor = GrpcInternalAuth.clientInterceptor(() -> "secret-123");
        ClientCall<String, String> intercepted = interceptor.interceptCall(
                mock(MethodDescriptor.class), CallOptions.DEFAULT, channel);

        intercepted.start(mock(ClientCall.Listener.class), new Metadata());

        org.mockito.ArgumentCaptor<Metadata> captor = org.mockito.ArgumentCaptor.forClass(Metadata.class);
        verify(underlyingCall).start(any(), captor.capture());
        assertEquals("secret-123", captor.getValue().get(GrpcInternalAuth.INTERNAL_KEY));
    }
}
