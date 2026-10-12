package com.xzll.common.grpc;

import com.xzll.common.config.GrpcClientConfig;
import com.xzll.common.util.ProtoConverterUtil;
import com.xzll.grpc.MessageServiceGrpc;
import lombok.extern.slf4j.Slf4j;

import jakarta.annotation.Resource;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadFactory;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;

/**
 * @Author: hzz
 * @Date: 2024/12/19
 * @Description: gRPC消息服务实现 - 类型化Push设计
 */
@Slf4j
public class ElegantGrpcMessageServiceImpl implements GrpcMessageService {

    private SmartGrpcClientManager grpcClientManager;
    
    private GrpcClientConfig grpcClientConfig;
    
    /**
     * 默认构造函数（用于 Spring @Resource 注入场景，不推荐）
     */
    public ElegantGrpcMessageServiceImpl() {
    }
    
    /**
     * 推荐的构造函数 - 通过构造函数注入依赖，确保依赖不为 null
     */
    public ElegantGrpcMessageServiceImpl(SmartGrpcClientManager grpcClientManager, GrpcClientConfig grpcClientConfig) {
        this.grpcClientManager = grpcClientManager;
        this.grpcClientConfig = grpcClientConfig;
    }
    
    // 为了兼容 @Resource 注入方式，提供 setter
    @Resource
    public void setGrpcClientManager(SmartGrpcClientManager grpcClientManager) {
        this.grpcClientManager = grpcClientManager;
    }
    
    @Resource
    public void setGrpcClientConfig(GrpcClientConfig grpcClientConfig) {
        this.grpcClientConfig = grpcClientConfig;
    }

    // CH08 根因修复：gRPC 异步推送专用有界线程池（原实现挤 ForkJoinPool.commonPool，
    // 并行度=CPU-1 且阻塞调用无 deadline，压测实测 ACK 送达率崩塌至 0.4%）
    // ch08 万级 QPS 实测调整：2000 msg/s 时 32 线程利用率 94%（每条含 Redis 路由+1s deadline
    // 的阻塞调用），排队致送达 P99 爆至秒级 → 扩 128 线程/队列 5000（IO 密集有界池）。
    private static final ThreadPoolExecutor GRPC_ASYNC_EXECUTOR = new ThreadPoolExecutor(
            128, 128, 60L, TimeUnit.SECONDS,
            new LinkedBlockingQueue<>(5000),
            new ThreadFactory() {
                private final AtomicInteger seq = new AtomicInteger(1);

                @Override
                public Thread newThread(Runnable r) {
                    Thread t = new Thread(r, "im-grpc-async-" + seq.getAndIncrement());
                    t.setDaemon(true);
                    return t;
                }
            },
            new ThreadPoolExecutor.CallerRunsPolicy());

    static {
        GRPC_ASYNC_EXECUTOR.allowCoreThreadTimeOut(true);
    }

    // ch08批B2(R07)：总超时兜底——withDeadlineAfter(1s) 只覆盖 gRPC 调用本身，
    // 不含池队列等待与 Redis 路由查询；饱和时调用方可能长时间挂起。orTimeout 从提交时刻起算。
    private static final long GRPC_TOTAL_TIMEOUT_SECONDS = 5;

    private static CompletableFuture<Boolean> withTotalTimeout(CompletableFuture<Boolean> future) {
        return future.orTimeout(GRPC_TOTAL_TIMEOUT_SECONDS, TimeUnit.SECONDS);
    }

    // ch08批A(A3)：暴露池水位供观测（business 侧采样日志使用），只读
    public static int getGrpcExecutorQueueSize() {
        return GRPC_ASYNC_EXECUTOR.getQueue().size();
    }

    public static int getGrpcExecutorActiveCount() {
        return GRPC_ASYNC_EXECUTOR.getActiveCount();
    }

    // 统计信息
    private final AtomicLong totalRequests = new AtomicLong(0);
    // v21：目标离线的 ACK 推送失败聚合（预期条件，限速日志用）
    private static final java.util.concurrent.atomic.LongAdder CLIENT_ACK_OFFLINE_COUNT =
            new java.util.concurrent.atomic.LongAdder();
    private static volatile long CLIENT_ACK_OFFLINE_LAST_LOG_MS = 0;
    private final AtomicLong successRequests = new AtomicLong(0);
    private final AtomicLong failureRequests = new AtomicLong(0);

    @Override
    public CompletableFuture<Boolean> sendServerAck(com.xzll.grpc.ServerAckPush push) {
        return withTotalTimeout(CompletableFuture.supplyAsync(() -> {
            totalRequests.incrementAndGet();
            try {
                SmartGrpcClientManager.GrpcStubWrapper stubWrapper = grpcClientManager.getStub(ProtoConverterUtil.longToSnowflakeString(push.getToUserId()));
                MessageServiceGrpc.MessageServiceBlockingStub stub = MessageServiceGrpc.newBlockingStub(stubWrapper.getChannelInfo().getChannel())
                        .withDeadlineAfter(1, TimeUnit.SECONDS);
                boolean success = stub.responseServerAck2Client(push).getSuccess();
                if (success) {
                    successRequests.incrementAndGet();
                    return true;
                } else {
                    failureRequests.incrementAndGet();
                    log.warn("发送服务端ACK返回失败: toUserId={}", push.getToUserId());
                    return false;
                }
            } catch (Exception e) {
                failureRequests.incrementAndGet();
                log.error("发送服务端ACK异常: {}", e.getMessage(), e);
                // 抛出运行时异常，让CompletableFuture捕获
                throw new RuntimeException("发送ServerAck失败: " + e.getMessage(), e);
            }
        }, GRPC_ASYNC_EXECUTOR));
    }

    @Override
    public CompletableFuture<Boolean> sendClientAck(com.xzll.grpc.ClientAckPush push) {
        // v36：改异步 stub——原实现 supplyAsync(阻塞 stub) 在 GRPC_ASYNC_EXECUTOR 池满时被
        // CallerRunsPolicy 弹回消费线程执行 1s-deadline 阻塞调用（v35 实测 96 消费线程 67 个被钉死，
        // 消费封顶 ~5.7K/s）。异步 stub 的 RTT 由 gRPC netty 事件循环承载，不占线程，回调完成 future。
        CompletableFuture<Boolean> future = new CompletableFuture<>();
        totalRequests.incrementAndGet();
        try {
            SmartGrpcClientManager.GrpcStubWrapper stubWrapper = grpcClientManager.getStub(ProtoConverterUtil.longToSnowflakeString(push.getToUserId()));
            MessageServiceGrpc.MessageServiceStub stub = MessageServiceGrpc.newStub(stubWrapper.getChannelInfo().getChannel())
                    .withDeadlineAfter(1, TimeUnit.SECONDS);
            stub.responseClientAck2Client(push, new io.grpc.stub.StreamObserver<com.xzll.grpc.WebBaseResponse>() {
                @Override
                public void onNext(com.xzll.grpc.WebBaseResponse value) {
                    boolean success = value.getSuccess();
                    if (success) {
                        successRequests.incrementAndGet();
                    } else {
                        failureRequests.incrementAndGet();
                    }
                    future.complete(success);
                }

                @Override
                public void onError(Throwable t) {
                    failureRequests.incrementAndGet();
                    // v21：目标离线（消费滞后+轮末断线交汇）为预期条件——排空期实测 104 万条/轮，
                    // 逐条日志本身成开销。计数 + 1s 聚合一条，细节由调用方按需记录。
                    CLIENT_ACK_OFFLINE_COUNT.increment();
                    long now = System.currentTimeMillis();
                    if (now - CLIENT_ACK_OFFLINE_LAST_LOG_MS >= 1000) {
                        CLIENT_ACK_OFFLINE_LAST_LOG_MS = now;
                        log.warn("发送客户端ACK失败(目标离线，预期条件): 累计{}次，最近: {}", CLIENT_ACK_OFFLINE_COUNT.sum(), t.getMessage());
                    }
                    future.complete(false);
                }

                @Override
                public void onCompleted() {
                }
            });
        } catch (Exception e) {
            failureRequests.incrementAndGet();
            CLIENT_ACK_OFFLINE_COUNT.increment();
            long now = System.currentTimeMillis();
            if (now - CLIENT_ACK_OFFLINE_LAST_LOG_MS >= 1000) {
                CLIENT_ACK_OFFLINE_LAST_LOG_MS = now;
                log.warn("发送客户端ACK失败(目标离线，预期条件): 累计{}次，最近: {}", CLIENT_ACK_OFFLINE_COUNT.sum(), e.getMessage());
            }
            future.complete(false);
        }
        // v36：不再包 withTotalTimeout/orTimeout——orTimeout 用 JDK 全局单线程 Delayer（一把全局锁），
        // 每消息一次的调度量把消费线程拖进全局锁竞争（实测 64/96 消费线程 park 在 DelayedWorkQueue.offer）。
        // 终态保证由 gRPC deadline 兜底：1s 内必有 onNext/onError 回调，future 必定 complete。
        return future;
    }

    @Override
    public CompletableFuture<Boolean> sendWithdrawMsg(com.xzll.grpc.WithdrawPush push) {
        return withTotalTimeout(CompletableFuture.supplyAsync(() -> {
            totalRequests.incrementAndGet();
            try {
                SmartGrpcClientManager.GrpcStubWrapper stubWrapper = grpcClientManager.getStub(ProtoConverterUtil.longToSnowflakeString(push.getToUserId()));
                MessageServiceGrpc.MessageServiceBlockingStub stub = MessageServiceGrpc.newBlockingStub(stubWrapper.getChannelInfo().getChannel())
                        .withDeadlineAfter(1, TimeUnit.SECONDS);
                boolean success = stub.sendWithdrawMsg2Client(push).getSuccess();
                if (success) {
                    successRequests.incrementAndGet();
                } else {
                    failureRequests.incrementAndGet();
                }
                return success;
            } catch (Exception e) {
                failureRequests.incrementAndGet();
                log.error("发送撤回消息失败: {}", e.getMessage(), e);
                return false;
            }
        }, GRPC_ASYNC_EXECUTOR));
    }

    @Override
    public CompletableFuture<Boolean> pushFriendRequest(com.xzll.grpc.FriendRequestPush push) {
        return withTotalTimeout(CompletableFuture.supplyAsync(() -> {
            totalRequests.incrementAndGet();
            try {
                SmartGrpcClientManager.GrpcStubWrapper stubWrapper = grpcClientManager.getStub(ProtoConverterUtil.longToSnowflakeString(push.getToUserId()));
                MessageServiceGrpc.MessageServiceBlockingStub stub = MessageServiceGrpc.newBlockingStub(stubWrapper.getChannelInfo().getChannel())
                        .withDeadlineAfter(1, TimeUnit.SECONDS);
                boolean success = stub.pushFriendRequest2Client(push).getSuccess();
                if (success) {
                    successRequests.incrementAndGet();
                } else {
                    failureRequests.incrementAndGet();
                }
                return success;
            } catch (Exception e) {
                failureRequests.incrementAndGet();
                log.error("发送好友请求推送失败: {}", e.getMessage(), e);
                return false;
            }
        }, GRPC_ASYNC_EXECUTOR));
    }

    @Override
    public CompletableFuture<Boolean> pushC2CMsg(com.xzll.grpc.C2CMsgPush push) {
        // v36：与 sendClientAck 同理改异步 stub——15K/s 消息推送会把阻塞线程池打满，
        // CallerRunsPolicy 把阻塞调用弹回调用线程（推送/消费线程），形成吞吐天花板。
        CompletableFuture<Boolean> future = new CompletableFuture<>();
        totalRequests.incrementAndGet();
        try {
            SmartGrpcClientManager.GrpcStubWrapper stubWrapper = grpcClientManager.getStub(ProtoConverterUtil.longToSnowflakeString(push.getTo()));
            MessageServiceGrpc.MessageServiceStub stub = MessageServiceGrpc.newStub(stubWrapper.getChannelInfo().getChannel())
                    .withDeadlineAfter(1, TimeUnit.SECONDS);
            stub.pushC2CMsg2Client(push, new io.grpc.stub.StreamObserver<com.xzll.grpc.WebBaseResponse>() {
                @Override
                public void onNext(com.xzll.grpc.WebBaseResponse value) {
                    boolean success = value.getSuccess();
                    if (success) {
                        successRequests.incrementAndGet();
                    } else {
                        failureRequests.incrementAndGet();
                    }
                    future.complete(success);
                }

                @Override
                public void onError(Throwable t) {
                    failureRequests.incrementAndGet();
                    log.warn("推送单聊消息失败: {}", t.getMessage());
                    future.complete(false);
                }

                @Override
                public void onCompleted() {
                }
            });
        } catch (Exception e) {
            failureRequests.incrementAndGet();
            log.error("推送单聊消息失败: {}", e.getMessage(), e);
            future.complete(false);
        }
        // v36：同 sendClientAck——去掉 orTimeout（全局 Delayer 锁竞争），gRPC deadline 保证终态回调。
        return future;
    }


    @Override
    public CompletableFuture<Boolean> pushPresence(com.xzll.grpc.PresencePush push) {
        return withTotalTimeout(CompletableFuture.supplyAsync(() -> {
            totalRequests.incrementAndGet();
            try {
                SmartGrpcClientManager.GrpcStubWrapper stubWrapper = grpcClientManager.getStub(
                        ProtoConverterUtil.longToSnowflakeString(push.getToUserId()));
                MessageServiceGrpc.MessageServiceBlockingStub stub = MessageServiceGrpc.newBlockingStub(
                        stubWrapper.getChannelInfo().getChannel()).withDeadlineAfter(1, TimeUnit.SECONDS);
                boolean success = stub.pushPresence2Client(push).getSuccess();
                if (success) {
                    successRequests.incrementAndGet();
                } else {
                    failureRequests.incrementAndGet();
                }
                return success;
            } catch (Exception e) {
                failureRequests.incrementAndGet();
                log.error("发送好友在线状态推送失败: {}", e.getMessage(), e);
                return false;
            }
        }, GRPC_ASYNC_EXECUTOR));
    }
    @Override
    public CompletableFuture<Boolean> pushFriendResponse(com.xzll.grpc.FriendResponsePush push) {
        return withTotalTimeout(CompletableFuture.supplyAsync(() -> {
            totalRequests.incrementAndGet();
            try {
                SmartGrpcClientManager.GrpcStubWrapper stubWrapper = grpcClientManager.getStub(ProtoConverterUtil.longToSnowflakeString(push.getToUserId()));
                MessageServiceGrpc.MessageServiceBlockingStub stub = MessageServiceGrpc.newBlockingStub(stubWrapper.getChannelInfo().getChannel())
                        .withDeadlineAfter(1, TimeUnit.SECONDS);
                boolean success = stub.pushFriendResponse2Client(push).getSuccess();
                if (success) {
                    successRequests.incrementAndGet();
                } else {
                    failureRequests.incrementAndGet();
                }
                return success;
            } catch (Exception e) {
                failureRequests.incrementAndGet();
                log.error("发送好友响应推送失败: {}", e.getMessage(), e);
                return false;
            }
        }, GRPC_ASYNC_EXECUTOR));
    }

    @Override
    public ServiceStats getServiceStats() {
        long total = totalRequests.get();
        long success = successRequests.get();
        long failure = failureRequests.get();
        double successRate = total > 0 ? (double) success / total : 0.0;
        
        return new ServiceStats(
                total,
                success,
                failure,
                0,  // activeConnections 暂未实现
                successRate,
                0L  // 平均响应时间暂未实现
        );
    }
}
