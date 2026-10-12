package com.xzll.common.grpc;

import io.grpc.CallOptions;
import io.grpc.Channel;
import io.grpc.ClientCall;
import io.grpc.ClientInterceptor;
import io.grpc.ForwardingClientCall;
import io.grpc.Metadata;
import io.grpc.MethodDescriptor;

import java.util.function.Supplier;

/**
 * SEC-18 F3: gRPC 跨节点中继共享密钥（CWE-306）。
 * <p>
 * 9091 transferC2CMsg 原为零认证明文端点（round 6 G2 载荷级坐实：伪造 from 端到端送达）。
 * 本类提供 metadata 键契约与客户端拦截器——服务端拦截器在 im-connect
 * （InternalAuthServerInterceptor），两侧共用 {@link #INTERNAL_KEY} 键与同一配置值
 * （grpc.client.internal-key；空值时服务端 fail-closed 全拒）。
 */
public final class GrpcInternalAuth {

    /** 跨节点中继共享密钥的 metadata 键 */
    public static final Metadata.Key<String> INTERNAL_KEY =
            Metadata.Key.of("x-internal-key", Metadata.ASCII_STRING_MARSHALLER);

    private GrpcInternalAuth() {
    }

    /**
     * 客户端拦截器：每次调用自动注入 x-internal-key（channel 级注册，跨节点中继全量生效）。
     *
     * @param keySupplier 配置值供应者（与调用方服务端共享同一密钥）
     */
    public static ClientInterceptor clientInterceptor(Supplier<String> keySupplier) {
        return new ClientInterceptor() {
            @Override
            public <ReqT, RespT> ClientCall<ReqT, RespT> interceptCall(
                    MethodDescriptor<ReqT, RespT> method, CallOptions callOptions, Channel next) {
                return new ForwardingClientCall.SimpleForwardingClientCall<ReqT, RespT>(
                        next.newCall(method, callOptions)) {
                    @Override
                    public void start(Listener<RespT> responseListener, Metadata headers) {
                        String key = keySupplier.get();
                        if (key != null && !key.isEmpty()) {
                            headers.put(INTERNAL_KEY, key);
                        }
                        super.start(responseListener, headers);
                    }
                };
            }
        };
    }
}
