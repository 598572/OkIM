package com.xzll.business.service.impl;

import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.common.grpc.GrpcMessageService;
import com.xzll.common.utils.RedissonUtils;
import com.xzll.grpc.ServerAckPush;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.mockito.junit.jupiter.MockitoSettings;
import org.mockito.quality.Strictness;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.concurrent.CompletableFuture;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.lenient;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * ch08批B1(N6)：ServerAck 离线预检——离线终止重试不空转，在线维持原重试链。
 */
@ExtendWith(MockitoExtension.class)
@MockitoSettings(strictness = Strictness.LENIENT)
class ServerAckSimpleRetryServiceB1Test {

    private static final String LOGIN_STATUS_KEY = "userLogin:status:";

    @Mock
    private GrpcMessageService grpcMessageService;

    @Mock
    private RocketMqProducerWrap rocketMqProducerWrap;

    @Mock
    private RedissonUtils redissonUtils;

    @InjectMocks
    private ServerAckSimpleRetryService service;

    @BeforeEach
    void setUp() {
        ReflectionTestUtils.setField(service, "retryEnabled", true);
        ReflectionTestUtils.setField(service, "maxRetries", 3);
        ReflectionTestUtils.setField(service, "delaysConfig", "5,30,300");
        ReflectionTestUtils.setField(service, "alertEnabled", false);
        ReflectionTestUtils.setField(service, "alertWebhookUrl", "");
        service.initConfig();
    }

    private ServerAckPush ackPush() {
        return ServerAckPush.newBuilder()
            .setClientMsgId(com.xzll.common.util.ProtoConverterUtil.uuidStringToBytes("550e8400-e29b-41d4-a716-446655440000"))
            .setMsgId(100L)
            .setToUserId(1000L)
            .setMsgReceivedStatus(1)
            .setReceiveTime(System.currentTimeMillis())
            .build();
    }

    @Test
    void offlineUser_noMqRetryQueued_terminalImmediately() {
        when(grpcMessageService.sendServerAck(any()))
            .thenReturn(CompletableFuture.failedFuture(new RuntimeException("user not online")));
        when(redissonUtils.getHashWithStringCodec(eq(LOGIN_STATUS_KEY), anyString())).thenReturn(null);

        CompletableFuture<Boolean> f = service.sendServerAckWithRetry(ackPush());

        assertFalse(f.join(), "离线终态：直接完成 false，不投 MQ 重试");
        verify(rocketMqProducerWrap, never()).sendDelayClusterEvent(anyString(), any(), anyString(), anyInt());
    }

    @Test
    void onlineUser_transientFailure_stillQueuesMqRetry() {
        when(grpcMessageService.sendServerAck(any()))
            .thenReturn(CompletableFuture.failedFuture(new RuntimeException("grpc timeout")));
        when(redissonUtils.getHashWithStringCodec(eq(LOGIN_STATUS_KEY), anyString())).thenReturn("5");
        when(rocketMqProducerWrap.sendDelayClusterEvent(anyString(), any(), anyString(), anyInt())).thenReturn(true);

        CompletableFuture<Boolean> f = service.sendServerAckWithRetry(ackPush());

        // 在线 + 瞬时失败：已投 MQ 延迟重试，future 以异常完成（既有契约）
        assertTrue(f.isCompletedExceptionally());
        verify(rocketMqProducerWrap).sendDelayClusterEvent(anyString(), any(), anyString(), eq(5));
    }

    @Test
    void precheckFailure_failsSafe_toOnlineRetryPath() {
        when(grpcMessageService.sendServerAck(any()))
            .thenReturn(CompletableFuture.failedFuture(new RuntimeException("grpc timeout")));
        when(redissonUtils.getHashWithStringCodec(eq(LOGIN_STATUS_KEY), anyString()))
            .thenThrow(new RuntimeException("redis down"));
        when(rocketMqProducerWrap.sendDelayClusterEvent(anyString(), any(), anyString(), anyInt())).thenReturn(true);

        service.sendServerAckWithRetry(ackPush());

        // 预检故障保守按在线处理，不引入新的丢确认风险
        verify(rocketMqProducerWrap).sendDelayClusterEvent(anyString(), any(), anyString(), eq(5));
    }

    @Test
    void handleMqRetry_offline_terminalNoGrpc() {
        ServerAckSimpleRetryService.ServerAckRetryEvent retryEvent = new ServerAckSimpleRetryService.ServerAckRetryEvent();
        retryEvent.setServerAckPush(ServerAckSimpleRetryService.ServerAckPushData.fromProtobuf(ackPush()));
        retryEvent.setRetryCount(1);
        retryEvent.setMaxRetries(3);

        lenient().when(redissonUtils.getHashWithStringCodec(eq(LOGIN_STATUS_KEY), anyString())).thenReturn("0");

        service.handleMqRetry(retryEvent);

        // 离线：不再发起 gRPC 空转（发送会失败且无下一次重试）
        verify(grpcMessageService, never()).sendServerAck(any());
    }
}
