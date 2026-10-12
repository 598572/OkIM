package com.xzll.connect.config;

import com.xzll.common.grpc.GrpcInternalAuth;
import io.grpc.Context;
import io.grpc.Contexts;
import io.grpc.Metadata;
import io.grpc.ServerCall;
import io.grpc.ServerCallHandler;
import io.grpc.ServerInterceptor;
import io.grpc.Status;
import lombok.extern.slf4j.Slf4j;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * SEC-18 F3: gRPC 服务端共享密钥拦截器（CWE-306）。
 * <p>
 * 9091 transferC2CMsg 原为零认证明文端点（round 6 G2 载荷级坐实）。本拦截器校验
 * metadata x-internal-key 与配置值（grpc.client.internal-key）的一致性：
 * <ul>
 *   <li>配置为空 → 一律 UNAUTHENTICATED（fail-closed，防裸奔部署；启动期 WARN 提示）</li>
 *   <li>缺失/不匹配 → UNAUTHENTICATED（常量时间比较，防时序探测）</li>
 *   <li>匹配 → 放行（跨节点中继正常链路，客户端侧由 GrpcInternalAuth 自动注入）</li>
 * </ul>
 * 不改跨节点中继的既有业务语义（在线目标不落库=round 6 G3 定案的业务设计，本批不动）。
 */
@Slf4j
public class InternalAuthServerInterceptor implements ServerInterceptor {

    private final java.util.function.Supplier<String> configuredKey;
    private final AtomicBoolean unconfiguredWarned = new AtomicBoolean(false);

    public InternalAuthServerInterceptor(java.util.function.Supplier<String> configuredKey) {
        this.configuredKey = configuredKey;
    }

    @Override
    public <ReqT, RespT> ServerCall.Listener<ReqT> interceptCall(
            ServerCall<ReqT, RespT> call, Metadata headers, ServerCallHandler<ReqT, RespT> next) {
        String expected = configuredKey.get();
        if (expected == null || expected.isEmpty()) {
            if (unconfiguredWarned.compareAndSet(false, true)) {
                log.warn("SEC-18: grpc.client.internal-key 未配置，跨节点 gRPC 中继全部拒绝（fail-closed）——请在 Nacos 配置后重启");
            }
            return reject(call, "internal key not configured");
        }

        String got = headers.get(GrpcInternalAuth.INTERNAL_KEY);
        if (got == null || !constantTimeEquals(expected, got)) {
            return reject(call, "invalid internal key");
        }
        return next.startCall(call, headers);
    }

    private <ReqT, RespT> ServerCall.Listener<ReqT> reject(ServerCall<ReqT, RespT> call, String reason) {
        call.close(Status.UNAUTHENTICATED.withDescription(reason), new Metadata());
        return new ServerCall.Listener<ReqT>() {
        };
    }

    /** 常量时间比较（防时序侧信道，MessageDigest.isEqual 语义） */
    private static boolean constantTimeEquals(String a, String b) {
        return MessageDigest.isEqual(
                a.getBytes(StandardCharsets.UTF_8), b.getBytes(StandardCharsets.UTF_8));
    }
}
