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
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.Mockito;
import org.redisson.api.RAtomicLong;
import org.springframework.test.util.ReflectionTestUtils;

import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.Base64;

import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.startsWith;
import static org.mockito.Mockito.doReturn;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * SEC-30 IP 锁定 DoS 放大修复单测：
 * 锁定/计数键改用真实客户端 IP（可信代理来源采信 XFF 第一跳，非可信来源忽略 XFF）；
 * 锁定期内有效 token 放行并解锁（只惩罚失败者）。
 */
class AuthHandlerTrustedProxyTest {

    private static final String NGINX_IP = "192.168.1.101"; // 可信代理（默认配置）
    private static final String ATTACKER_XFF = "1.2.3.4";

    private AuthHandler handler;
    private RedissonUtils redissonUtils;
    private ChannelHandlerContext ctx;
    private Channel channel;
    private ChannelPipeline pipeline;
    private final Attribute<String> uidAttr = mock(Attribute.class);
    private RAtomicLong failureCounter;
    private InetSocketAddress remoteAddress;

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
        remoteAddress = new InetSocketAddress(NGINX_IP, 54321);
        doReturn(remoteAddress).when(channel).remoteAddress();
        when(redissonUtils.getAtomicLong(anyString())).thenReturn(failureCounter);
        when(failureCounter.incrementAndGet()).thenReturn(1L);

        ReflectionTestUtils.setField(handler, "redissonUtils", redissonUtils);
        ReflectionTestUtils.setField(handler, "authEnabled", true);
        ReflectionTestUtils.setField(handler, "tokenExpireCheck", false);
        ReflectionTestUtils.setField(handler, "maxAuthFailures", 50);
        ReflectionTestUtils.setField(handler, "lockoutDurationMinutes", 1);
        // SEC-30: @Value 非 Spring 上下文不生效，显式注入默认可信代理配置
        ReflectionTestUtils.setField(handler, "trustedProxiesConfig", "192.168.1.101");
    }

    @AfterEach
    void tearDown() {
        Mockito.framework().clearInlineMocks();
    }

    private FullHttpRequest request(String... headers) {
        DefaultFullHttpRequest req = new DefaultFullHttpRequest(
                HttpVersion.HTTP_1_1, HttpMethod.GET, "/websocket?userId=111");
        for (int i = 0; i + 1 < headers.length; i += 2) {
            req.headers().set(headers[i], headers[i + 1]);
        }
        return req;
    }

    private String fakeJwt(String uid) {
        String payload = "{\"id\":\"" + uid + "\",\"device_type\":1}";
        String b64 = Base64.getUrlEncoder().withoutPadding()
                .encodeToString(payload.getBytes(StandardCharsets.UTF_8));
        return "h." + b64 + ".s";
    }

    private void stubTokenStoreHas(String uid) {
        when(redissonUtils.getString(org.mockito.ArgumentMatchers.startsWith("userLogin:token:")))
                .thenReturn(uid);
    }

    /** 可信代理+XFF 的失败 → 计数键=im:auth:failure:1.2.3.4（真实客户端 IP，非代理 IP） */
    @Test
    void sec30_failureCountedUnderXffIp() {
        handler.channelRead(ctx, request("X-Forwarded-For", ATTACKER_XFF, "token", "garbage"));

        verify(redissonUtils).getAtomicLong("im:auth:failure:" + ATTACKER_XFF);
        verify(redissonUtils, never()).getAtomicLong("im:auth:failure:" + NGINX_IP);
        verify(channel).close();
    }

    /** 多级 XFF 取第一跳 */
    @Test
    void sec30_multiHopXffTakesFirstHop() {
        handler.channelRead(ctx, request(
                "X-Forwarded-For", "5.6.7.8, 10.0.0.2, 192.168.1.101", "token", "garbage"));

        verify(redissonUtils).getAtomicLong("im:auth:failure:5.6.7.8");
    }

    /** 非可信来源伪造 XFF → 忽略 XFF，键=真实 remoteAddress（伪造抵抗） */
    @Test
    void sec30_forgedXffFromUntrustedSourceIgnored() {
        remoteAddress = new InetSocketAddress("10.0.0.9", 54321); // 直连攻击者
        doReturn(remoteAddress).when(channel).remoteAddress();

        handler.channelRead(ctx, request("X-Forwarded-For", ATTACKER_XFF, "token", "garbage"));

        verify(redissonUtils).getAtomicLong("im:auth:failure:10.0.0.9");
        verify(redissonUtils, never()).getAtomicLong("im:auth:failure:" + ATTACKER_XFF);
    }

    /** 可信代理无 XFF → 回退 X-Real-IP */
    @Test
    void sec30_xRealIpFallback() {
        handler.channelRead(ctx, request("X-Real-IP", "7.7.7.7", "token", "garbage"));

        verify(redissonUtils).getAtomicLong("im:auth:failure:7.7.7.7");
    }

    /** 锁定期+有效 token → 放行并清除该 IP 锁定（只惩罚失败者） */
    @Test
    void sec30_lockedIpWithValidTokenUnlocksAndPasses() {
        String clientIp = "9.9.9.9";
        remoteAddress = new InetSocketAddress(clientIp, 54321);
        doReturn(remoteAddress).when(channel).remoteAddress();
        when(redissonUtils.getString("im:auth:locked:" + clientIp)).thenReturn("locked");
        stubTokenStoreHas("111");

        handler.channelRead(ctx, request("token", fakeJwt("111")));

        verify(redissonUtils).deleteString("im:auth:locked:" + clientIp);
        verify(uidAttr).setIfAbsent("111");
        verify(pipeline).remove(handler);
    }

    /** 锁定期+垃圾 token → 仍拒绝（锁定惩罚不因 F2 失效） */
    @Test
    void sec30_lockedIpWithGarbageTokenStillRejected() {
        String clientIp = "9.9.9.9";
        remoteAddress = new InetSocketAddress(clientIp, 54321);
        doReturn(remoteAddress).when(channel).remoteAddress();
        when(redissonUtils.getString("im:auth:locked:" + clientIp)).thenReturn("locked");

        handler.channelRead(ctx, request("token", "garbage"));

        verify(channel).close();
        verify(redissonUtils, never()).deleteString("im:auth:locked:" + clientIp);
    }

    /** 锁定键隔离：不同 XFF IP 的失败互不影响（1.2.3.4 的失败不污染 5.6.7.8 的键） */
    @Test
    void sec30_differentXffIpsIsolated() {
        handler.channelRead(ctx, request("X-Forwarded-For", ATTACKER_XFF, "token", "garbage"));

        verify(redissonUtils, never()).getAtomicLong("im:auth:failure:5.6.7.8");
        verify(redissonUtils).getAtomicLong("im:auth:failure:" + ATTACKER_XFF);
    }
}
