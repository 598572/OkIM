package com.xzll.connect.strategy.impl.c2c;

import com.google.protobuf.ByteString;
import com.xzll.common.util.ProtoConverterUtil;
import com.xzll.connect.cluster.provider.C2CMsgProvider;
import com.xzll.connect.service.C2CMsgRetryService;
import com.xzll.grpc.C2CSendReq;
import com.xzll.grpc.ImProtoRequest;
import com.xzll.grpc.MsgType;
import io.netty.channel.ChannelHandlerContext;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.exceptions.verification.WantedButNotInvoked;
import org.mockito.ArgumentCaptor;
import org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor;

import java.util.UUID;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.atomic.AtomicInteger;

import static org.junit.jupiter.api.Assertions.assertDoesNotThrow;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.doAnswer;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.atLeastOnce;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * ch08 v12（作者拍板回归同步）单测：入口 MQ 发送同步化后的交换语义。
 * SEND_OK → 确认后续处理（ACK+投递）必须整体挪进 mqCallbackExecutor；
 * 发送失败 → 不进池、不登记重推（SDK 超时重发兜底）；
 * 投递池拒绝 → ACK 走轻写兜底 + 投递登记重推队列。
 */
class C2CMsgSendProtoStrategySyncSendTest {

    private static final long MSG_ID = 2097847220483518832L;

    private C2CMsgSendProtoStrategyImpl strategy;
    private C2CMsgProvider provider;
    private ThreadPoolTaskExecutor mqCallbackExecutor;
    private C2CMsgRetryService retryService;
    private ChannelHandlerContext ctx;

    @BeforeEach
    void setUp() throws Exception {
        strategy = new C2CMsgSendProtoStrategyImpl();
        provider = mock(C2CMsgProvider.class);
        mqCallbackExecutor = mock(ThreadPoolTaskExecutor.class);
        retryService = mock(C2CMsgRetryService.class);
        ctx = mock(ChannelHandlerContext.class);

        // ch08 §12.17：批量聚合器注入"禁用"stub（submit 恒 false）——用例聚焦逐条同步语义，
        // 生产中 nacos 开关关闭时 exchange 走完全相同的回退路径
        inject("c2CIngressBatcher", new com.xzll.connect.cluster.mq.C2CIngressBatcher() {
            @Override
            public boolean submit(com.xzll.common.pojo.request.C2CSendMsgAO packet,
                                  Runnable onSuccess, Runnable onFailure) {
                return false;
            }
        });
        // ch08 §12.21：注入真实条带执行器（自包含组件，直接可用）
        com.xzll.connect.cluster.mq.DeliveryStripeExecutor stripe =
                new com.xzll.connect.cluster.mq.DeliveryStripeExecutor();
        stripe.start();
        inject("c2CDeliveryStripeExecutor", stripe);
        inject("c2CMsgProvider", provider);
        inject("mqCallbackExecutor", mqCallbackExecutor);
        inject("c2CMsgRetryService", retryService);
        // redissonUtils 用于 routeAndDeliver 的路由查询，mock 返回 null 走离线分支（不依赖外部状态）
        inject("redissonUtils", mock(com.xzll.common.utils.RedissonUtils.class));
        // imConnectAckConfig 保持 null → early-ack 关闭，用例聚焦 MQ 同步语义
    }

    private void inject(String fieldName, Object value) throws Exception {
        var field = C2CMsgSendProtoStrategyImpl.class.getDeclaredField(fieldName);
        field.setAccessible(true);
        field.set(strategy, value);
    }

    private ImProtoRequest c2cSendRequest() {
        C2CSendReq req = C2CSendReq.newBuilder()
                .setClientMsgId(ProtoConverterUtil.uuidStringToBytes(UUID.randomUUID().toString()))
                .setMsgId(MSG_ID)
                .setFrom(151394720775L)
                .setTo(151394720774L)
                .setContent("sync-path-test")
                .setTime(System.currentTimeMillis())
                .build();
        return ImProtoRequest.newBuilder()
                .setType(MsgType.C2C_SEND)
                .setPayload(ByteString.copyFrom(req.toByteArray()))
                .build();
    }

    @Test
    void sendOkMustHandConfirmWorkToDeliveryStripe() throws Exception {
        // ch08 §12.21：确认后的投递改按接收方条带执行（同接收方 FIFO）。
        // 注入的是真实条带执行器——异步执行，等待其落条带完成后断言投递链路推进。
        when(provider.sendC2CMsg(any())).thenReturn(true);
        when(provider.offLineMsg(any())).thenReturn(true);

        strategy.exchange(ctx, c2cSendRequest());

        verify(provider).sendC2CMsg(any());
        verify(retryService, never()).addToRetryQueue(any());

        // 条带任务异步执行：等待 routeAndDeliver 跑完（redisson 返回 null → 离线登记 MQ）
        long deadline = System.currentTimeMillis() + 3000;
        while (System.currentTimeMillis() < deadline) {
            try {
                verify(provider, atLeastOnce()).offLineMsg(any());
                return;
            } catch (WantedButNotInvoked e) {
                Thread.sleep(20);
            }
        }
        verify(provider, atLeastOnce()).offLineMsg(any());
    }

    @Test
    void sendFailMustRetryOnceOnPoolThenGiveUpToRetryQueue() throws Exception {
        // 第一次发送失败 → 池内延迟重试；重试也失败 → 盲登记兜底（不丢消息）
        when(provider.sendC2CMsg(any())).thenReturn(false);
        doAnswer(inv -> { ((Runnable) inv.getArgument(0)).run(); return null; })
                .when(mqCallbackExecutor).execute(any(Runnable.class));

        strategy.exchange(ctx, c2cSendRequest());

        verify(provider, times(2)).sendC2CMsg(any());
        verify(retryService).addToRetryQueueBatched(any(), isNull());
    }

    @Test
    void sendFailThenRetrySuccessMustRestoreConfirmFlow() throws Exception {
        // 首次失败、池内重试成功 → 走正常确认+投递（conf 链路完整，不产生 unsettled）
        AtomicInteger calls = new AtomicInteger();
        when(provider.sendC2CMsg(any())).thenAnswer(inv -> calls.incrementAndGet() == 2);
        when(provider.offLineMsg(any())).thenReturn(true);
        doAnswer(inv -> { ((Runnable) inv.getArgument(0)).run(); return null; })
                .when(mqCallbackExecutor).execute(any(Runnable.class));

        strategy.exchange(ctx, c2cSendRequest());

        verify(provider, times(2)).sendC2CMsg(any());
        verify(retryService, never()).addToRetryQueueBatched(any(), eq(null));
        // 重试成功后必须推进投递链路（redisson mock 返回 null → 离线登记分支）
        verify(provider).offLineMsg(any());
    }

    @Test
    void poolRejectOnFailurePathMustFallBackToBlindRegister() throws Exception {
        when(provider.sendC2CMsg(any())).thenReturn(false);
        doThrow(new RejectedExecutionException("pool full"))
                .when(mqCallbackExecutor).execute(any(Runnable.class));

        assertDoesNotThrow(() -> strategy.exchange(ctx, c2cSendRequest()));

        // 投递池也拒绝 → 直接盲登记（唯一出路），不丢消息
        verify(provider, times(1)).sendC2CMsg(any());
        verify(retryService).addToRetryQueueBatched(any(), eq(null));
    }
}
