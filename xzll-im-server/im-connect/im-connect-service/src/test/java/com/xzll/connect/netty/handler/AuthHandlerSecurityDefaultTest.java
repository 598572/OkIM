package com.xzll.connect.netty.handler;

import com.xzll.common.constant.ImConstant;
import com.xzll.common.utils.RedissonUtils;
import io.netty.channel.Channel;
import io.netty.channel.ChannelHandlerContext;
import io.netty.channel.ChannelPipeline;
import io.netty.handler.codec.http.DefaultFullHttpRequest;
import io.netty.handler.codec.http.FullHttpRequest;
import io.netty.handler.codec.http.HttpMethod;
import io.netty.handler.codec.http.HttpVersion;
import io.netty.util.Attribute;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.redisson.api.RAtomicLong;
import org.springframework.test.util.ReflectionTestUtils;

import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.Base64;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.doReturn;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * SEC-18 F2 认证分支收紧单测（零凭据连接根因修复）：
 * test 分支（authEnabled=false 信任 uid 头）与白名单分支（信任 uid 头）删除后，
 * 任何连接必须携带有效 token；uid 头彻底忽略（token 优先）。
 * <p>
 * 风格：纯 Mockito + 真实 DefaultFullHttpRequest，不启 netty。
 */
class AuthHandlerSecurityDefaultTest {

    private AuthHandler handler;
    private RedissonUtils redissonUtils;
    private ChannelHandlerContext ctx;
    private Channel channel;
    private ChannelPipeline pipeline;
    @SuppressWarnings("unchecked")
    private final Attribute<String> uidAttr = mock(Attribute.class);
    private RAtomicLong failureCounter;

    @BeforeEach
    void setUp() {
        handler = new AuthHandler();
        redissonUtils = mock(RedissonUtils.class);
        ctx = mock(ChannelHandlerContext.class);
        channel = mock(Channel.class);
        pipeline = mock(ChannelPipeline.class);
        failureCounter = mock(RAtomicLong.class);

        doReturn(channel).when(ctx).channel();
        doReturn(pipeline).when(ctx).pipeline();
        doReturn(uidAttr).when(channel).attr(ImConstant.USER_ID_KEY);
        doReturn(new InetSocketAddress("10.0.0.1", 12345)).when(channel).remoteAddress();
        when(redissonUtils.getAtomicLong(anyString())).thenReturn(failureCounter);
        when(failureCounter.incrementAndGet()).thenReturn(1L);

        ReflectionTestUtils.setField(handler, "redissonUtils", redissonUtils);
        ReflectionTestUtils.setField(handler, "authEnabled", false);   // 部署现状（Nacos false）下也必须强制 token
        ReflectionTestUtils.setField(handler, "tokenExpireCheck", false);
        ReflectionTestUtils.setField(handler, "maxAuthFailures", 50);
        ReflectionTestUtils.setField(handler, "lockoutDurationMinutes", 1);
    }

    private FullHttpRequest request(String token, String uidHeader) {
        DefaultFullHttpRequest req = new DefaultFullHttpRequest(
                HttpVersion.HTTP_1_1, HttpMethod.GET, "/websocket?userId=999");
        if (token != null) {
            req.headers().set("token", token);
        }
        if (uidHeader != null) {
            req.headers().set("uid", uidHeader);
        }
        return req;
    }

    /** authEnabled=false（部署现状）+ 无 token → 连接关闭，test 模式不再放行 */
    @Test
    void sec18f2_authDisabledStillRequiresToken() {
        handler.channelRead(ctx, request(null, null));

        verify(channel).close();
        verify(uidAttr, never()).setIfAbsent(any());
        verify(pipeline, never()).remove(any(AuthHandler.class));
    }

    /** uid 头冒用（无 token）→ 不再被信任为身份，连接关闭 */
    @Test
    void sec18f2_uidHeaderAloneNotTrusted() {
        handler.channelRead(ctx, request(null, "999"));

        verify(channel).close();
        verify(uidAttr, never()).setIfAbsent(any());
    }

    /** token=A(111) + uid 头=B(999) → token 优先，绑定 A */
    @Test
    void sec18f2_uidHeaderSpoofIgnoredWhenTokenPresent() {
        String token = fakeJwt("111");
        stubTokenStoreHas("111");

        handler.channelRead(ctx, request(token, "999"));

        verify(uidAttr).setIfAbsent("111");
        verify(pipeline).remove(handler);
        verify(ctx).fireChannelRead(any());
    }

    /** 合法 token（无 uid 头）→ 正常认证（回归守卫） */
    @Test
    void sec18f2_validTokenStillAccepted() {
        String token = fakeJwt("111");
        stubTokenStoreHas("111");

        handler.channelRead(ctx, request(token, null));

        verify(uidAttr).setIfAbsent("111");
        verify(pipeline).remove(handler);
        verify(ctx).fireChannelRead(any());
    }

    /** 垃圾 token → 拒绝（回归守卫） */
    @Test
    void sec18f2_garbageTokenRejected() {
        handler.channelRead(ctx, request("garbage-token", null));

        verify(channel).close();
        verify(uidAttr, never()).setIfAbsent(any());
    }

    /** 构造三段式假 JWT（payload: id/device_type，base64url）——仅验证格式链，非真实签名 */
    private String fakeJwt(String uid) {
        String payload = "{\"id\":\"" + uid + "\",\"device_type\":1}";
        String b64 = Base64.getUrlEncoder().withoutPadding()
                .encodeToString(payload.getBytes(StandardCharsets.UTF_8));
        return "h." + b64 + ".s";
    }

    /** 仅对 token 存储键 stub 命中（其余键——IP 锁定等——走 mock 默认 null=未锁定） */
    private void stubTokenStoreHas(String uid) {
        when(redissonUtils.getString(org.mockito.ArgumentMatchers.startsWith("userLogin:token:")))
                .thenReturn(uid);
    }
}
