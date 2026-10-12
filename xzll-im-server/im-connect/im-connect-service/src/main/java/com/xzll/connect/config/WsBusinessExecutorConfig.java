package com.xzll.connect.config;

import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Primary;
import org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor;
import java.util.concurrent.ThreadPoolExecutor;

/**
 * WS 入口业务线程池（CH08 根因修复；ch08批B2(R06) 拒绝策略收口）。
 *
 * 修复背景：c2c 入口消息处理（1 次同步 MQ 顺序发送 + 3-4 次 Redis 往返 + 可能的跨节点
 * gRPC 转发）此前运行在 Spring Boot 默认 applicationTaskExecutor 上——core=8、队列无界，
 * 8 线程 × 每条 20-30ms 阻塞 I/O ≈ 300-400 条/s，正是压测实测的饱和断崖；且队列 >1000 时
 * 静默丢消息（无背压、无 ACK）。
 *
 * 批B2(R06)：拒绝策略 CallerRuns → Abort。CallerRuns 在饱和时把阻塞 I/O 任务回落到
 * Netty event loop 执行，会拖慢同 event loop 上其他连接与心跳——这正是"禁止阻塞任务回落
 * Netty"要防的形态。现改为：消息分发被拒 → 立即回"服务忙"失败响应（客户端可重发，诚实背压）；
 * 断连清理/握手后离线补推改走独立小池 wsCleanupExecutor，与消息链路隔离。
 */
@Configuration
public class WsBusinessExecutorConfig {

    @Bean(destroyMethod = "shutdown")
    @Primary
    public ThreadPoolTaskExecutor wsBusinessExecutor() {
        ThreadPoolTaskExecutor executor = new ThreadPoolTaskExecutor();
        // v17：64/128→256/256——ws-biz 同时承载入口(同步MQ发送)/dack(重试删除)/跨节点转发三类任务，
        // 5K 实测发送 RT 抖动时队列冲到 1732 深，dack 删除被排队数秒 → 扫描器抢先重推（dup 超标）。
        // 线程是 IO 等待为主，256 线程直接压低排队延迟，保住"删除先于扫描"的时序。
        executor.setCorePoolSize(256);
        executor.setMaxPoolSize(256);
        // v20（10K 实测教训）：队列 2000 在批缓冲满回退逐条同步时瞬间打满（单轮 7.8 万次
        // Abort"服务忙"），扩到 20000 吸收回退风暴，把拒绝留给真正的容量极限。
        executor.setQueueCapacity(20000);
        executor.setKeepAliveSeconds(60);
        executor.setThreadNamePrefix("ws-biz-");
        // 批B2(R06)：Abort——拒绝时由调用方 catch RejectedExecutionException 走显式失败路径
        executor.setRejectedExecutionHandler(new ThreadPoolExecutor.AbortPolicy());
        executor.setWaitForTasksToCompleteOnShutdown(false);
        executor.initialize();
        return executor;
    }

    /**
     * 批B2(R06)：非消息类后台任务专用池（断连清理、握手后离线补推）。
     * 与消息业务池隔离：清理任务饱和不影响消息链路；被拒绝时任务本身可安全跳过
     * （断连清理有重连兜底，离线补推有客户端拉取兜底）。
     */
    /**
     * ch08批D(P07)：通用异步任务池——替代 UserPresenceServiceImpl/GroupServerMemberServiceImpl
     * 中 5 处无 executor 的 CompletableFuture.runAsync（原挤 ForkJoinPool.commonPool，
     * 并行度=CPU-1 且与 JVM 全局共享，好友在线推送/群分片更新会与业务线程争抢）。
     */
    @Bean(destroyMethod = "shutdown")
    public ThreadPoolTaskExecutor connectAsyncExecutor() {
        ThreadPoolTaskExecutor executor = new ThreadPoolTaskExecutor();
        executor.setCorePoolSize(16);
        executor.setMaxPoolSize(32);
        executor.setQueueCapacity(2000);
        executor.setKeepAliveSeconds(60);
        executor.setThreadNamePrefix("connect-async-");
        executor.setRejectedExecutionHandler(new ThreadPoolExecutor.AbortPolicy());
        executor.setWaitForTasksToCompleteOnShutdown(false);
        executor.initialize();
        return executor;
    }

    /**
     * ch08 万级 QPS：MQ 异步发送回调续处理器——入口异步化后，broker 确认回调里的
     * 投递链路（Redis 路由/重试登记/推送）转移到本池执行，避免 RocketMQ 客户端
     * 回调线程被阻塞拖垮全部回调。
     * ch08 批E（10K 元凶修复）：原 CallerRuns 在池饱和时让 routeAndDeliver（Redis+
     * 500ms gRPC）直接跑在 RocketMQ 回调线程上，实测把 MQ 往返推到 7.5~30s、在途闸
     * 全满——回调线程必须永不阻塞。改为 AbortPolicy：拒绝的投递由调用方兜底登记
     * 重推队列（消息不丢），见 C2CMsgSendProtoStrategyImpl。
     * v12→v13（同步发送时代）：入口改同步后本池承接全部 10K/s 的投递任务（IO 型），
     * 32/64 在 Redis 变慢时队列打满 → 兜底路径（逐条 Redis Lua）被走成主路径，反把
     * ws-biz 拖死。扩到 128/256 让拒绝回到罕见分支（线程是 IO 等待，不是 CPU）。
     */
    @Bean(destroyMethod = "shutdown")
    public ThreadPoolTaskExecutor mqCallbackExecutor() {
        ThreadPoolTaskExecutor executor = new ThreadPoolTaskExecutor();
        // ch08 §12.20（单机投递池扩容）：connect 单机化后全部 ~5K/s 投递任务落在本池，
        // 128/256 + 队列 2000 实测被打满（队列顶死 2000 → 回调被拒 → 投递落 5s 级扫描器
        // 重推，DeliveryP99 19.7s/OnTime 17%）。IO 等待型任务，256/256 + 队列 20000
        // 让拒绝回到罕见分支，投递在池内消化而非落入秒级重推。
        executor.setCorePoolSize(256);
        executor.setMaxPoolSize(256);
        executor.setQueueCapacity(20000);
        executor.setKeepAliveSeconds(60);
        executor.setThreadNamePrefix("mq-callback-");
        executor.setRejectedExecutionHandler(new ThreadPoolExecutor.AbortPolicy());
        executor.setWaitForTasksToCompleteOnShutdown(false);
        executor.initialize();
        return executor;
    }

    @Bean(destroyMethod = "shutdown")
    public ThreadPoolTaskExecutor wsCleanupExecutor() {
        ThreadPoolTaskExecutor executor = new ThreadPoolTaskExecutor();
        executor.setCorePoolSize(8);
        executor.setMaxPoolSize(16);
        executor.setQueueCapacity(2000);
        executor.setKeepAliveSeconds(60);
        executor.setThreadNamePrefix("ws-cleanup-");
        executor.setRejectedExecutionHandler(new ThreadPoolExecutor.AbortPolicy());
        executor.setWaitForTasksToCompleteOnShutdown(false);
        executor.initialize();
        return executor;
    }

    /**
     * v17：ACK 快速通道——dack/群ack 上行处理（重试条目删除 + 回执聚合入批），
     * 与 wsBusinessExecutor 隔离。这两步是微秒级内存操作，但却是"删除先于扫描器重推"
     * 的时序关键路径：5K 实测与入口/转发同池时被排队数秒，删除迟到 → 扫描器抢先重推
     * → dup 率 0.23% 超标。独立小池保证删除延迟恒定在毫秒级。
     */
    @Bean(destroyMethod = "shutdown")
    public ThreadPoolTaskExecutor c2cAckExecutor() {
        ThreadPoolTaskExecutor executor = new ThreadPoolTaskExecutor();
        // v20（10K 实测教训）：16/32 + 队列 2000 是 5K 校准值——10K/s dack 洪流下队列常驻打满，
        // 单轮拒收 14 万条 dack（回"服务忙"→gen 重发），dack 迟到 P95 1.9s → "登记先行"的重试
        // 条目 2s 内删不掉 → 扫描器抢跑重推（dup 2.5%）→ 赛后 35.8 万积压条目被批量标离线。
        // 扩到 96/96 + 队列 20000（与 mq-callback 同级），让 dack 删除恒定毫秒级。
        executor.setCorePoolSize(96);
        executor.setMaxPoolSize(96);
        executor.setQueueCapacity(20000);
        executor.setKeepAliveSeconds(60);
        executor.setThreadNamePrefix("c2c-ack-");
        executor.setRejectedExecutionHandler(new ThreadPoolExecutor.AbortPolicy());
        executor.setWaitForTasksToCompleteOnShutdown(false);
        executor.initialize();
        return executor;
    }
}
