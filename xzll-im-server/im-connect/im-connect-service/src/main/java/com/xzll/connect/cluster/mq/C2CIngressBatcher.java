package com.xzll.connect.cluster.mq;

import cn.hutool.json.JSONUtil;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.connect.cluster.provider.C2CMsgProvider;
import com.xzll.connect.config.RocketMqConfig;
import com.xzll.connect.metrics.ConnectMetrics;
import jakarta.annotation.PostConstruct;
import jakarta.annotation.PreDestroy;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.apache.rocketmq.common.message.Message;
import org.apache.rocketmq.common.message.MessageQueue;
import org.springframework.stereotype.Component;

import java.util.List;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.Executor;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;

/**
 * ch08 §12.17：入口 MQ 微批量聚合器（ingress micro-batching）。
 *
 * 问题：5K msg/s 时入口逐条同步发送把 4 producer 通道 / broker 发送处理打到饱和
 * （RT 尾部 → ws-biz 线程堆积 → ACK P99 爆 200ms 预算）。单条 RPC 改批量后，
 * 发送调用次数降 ~10-50×，broker 侧一次 RPC 整批落盘确认。
 *
 * 设计（照 dack collector 已验证模式）：
 * - 按 msgId 哈希分组到写队列（与 MessageQueueSelector 同算式：abs(hash) % size），
 *   同组 FIFO 攒批，批量发送天然保序，与既有顺序语义一致；
 * - 时间窗口（默认 10ms）+ 单批上限（默认 200）自适应：低流量窗口攒不满=小批，
 *   高流量窗口自然满批，无需流量探测；
 * - flush 用同步批量发送：SEND_OK = 整批 broker 已确认，逐条回调 onSuccess
 *   （earlyAck+投递）；失败逐条 onFailure（500ms 重试一次→盲登记重试队列，
 *   与旧同步失败路径完全同语义），绝不丢"已承诺"消息；
 * - 缓冲总容量封顶（默认 4096）：满则该条回退直发（背压逃生口，指标可见）；
 * - 开关/窗口/上限全部 nacos 可配（im.rocket.producer.ingressBatch*），
 *   enabled=false 时 submit 直通 false，调用方走旧逐条路径，零行为变化。
 */
@Slf4j
@Component
public class C2CIngressBatcher {

    private static final String C2C_TOPIC = ImConstant.TopicConstant.XZLL_C2CMSG_TOPIC;

    @Resource
    private RocketMqProducerWrap rocketMqProducerWrap;
    @Resource
    private RocketMqConfig rocketMqConfig;

    /** 测试 seam：批量发送函数（生产=wrap::sendBatchToQueue） */
    interface BatchSender {
        void send(String topic, List<Message> msgs, MessageQueue mq, Runnable onOk, java.util.function.Consumer<Throwable> onFail);
    }

    /** 活配置快照（每次 submit/sweep 现读，nacos 刷新即时生效） */
    static final class Settings {
        boolean enabled;
        int windowMs;
        int maxBatch;
        int bufferCap;
        int maxBytes;

        static Settings disabled() {
            Settings s = new Settings();
            s.enabled = false;
            return s;
        }
    }

    static final class PendingMsg {
        final Message message;
        final Runnable onSuccess;
        final Runnable onFailure;
        final long enqueueNanos;
        volatile long drainedNanos;

        PendingMsg(Message message, Runnable onSuccess, Runnable onFailure) {
            this.message = message;
            this.onSuccess = onSuccess;
            this.onFailure = onFailure;
            this.enqueueNanos = System.nanoTime();
        }
    }

    /** 每个 (topic,队列) 一个 FIFO 组；组数量以写队列数为上界（~8），常驻不清理（防 remove/add 竞态丢消息） */
    private final java.util.concurrent.ConcurrentHashMap<MessageQueue, ConcurrentLinkedQueue<PendingMsg>> groups =
            new java.util.concurrent.ConcurrentHashMap<>();
    /** 同组串行 flush 守卫：保证组内严格单线程出队，批量保序不被并发 flush 破坏 */
    private final java.util.concurrent.ConcurrentHashMap<MessageQueue, AtomicBoolean> inFlight =
            new java.util.concurrent.ConcurrentHashMap<>();
    private final AtomicInteger bufferedTotal = new AtomicInteger();
    private final AtomicLong lastFlushAt = new AtomicLong();

    /** 路由快照：sweep 刷新、submit 取用；MessageQueue 对象自带 brokerName，提交即定格 */
    private volatile List<MessageQueue> routeSnapshot = java.util.Collections.emptyList();

    private BatchSender batchSender;
    private java.util.function.Supplier<List<MessageQueue>> routeSupplier;
    private java.util.function.Supplier<Settings> settingsSupplier;
    private Executor flushExecutor;
    private java.util.concurrent.ScheduledExecutorService sweepTimer;
    private java.util.concurrent.ScheduledExecutorService routeRefresher;

    public C2CIngressBatcher() {
    }

    /** 测试构造：注入 fake sender/路由/配置与同步 executor */
    C2CIngressBatcher(BatchSender batchSender,
                      java.util.function.Supplier<List<MessageQueue>> routeSupplier,
                      java.util.function.Supplier<Settings> settingsSupplier,
                      Executor flushExecutor) {
        this.batchSender = batchSender;
        this.routeSupplier = routeSupplier;
        this.settingsSupplier = settingsSupplier;
        this.flushExecutor = flushExecutor;
    }

    @PostConstruct
    void start() {
        this.batchSender = (topic, msgs, mq, onOk, onFail) ->
                rocketMqProducerWrap.sendBatchToQueueAsync(topic, msgs, mq, onOk, onFail::accept);
        this.routeSupplier = () -> rocketMqProducerWrap.topicWriteQueues(C2C_TOPIC);
        this.settingsSupplier = this::liveSettings;
        // ch08 §12.21（尾部归因①）：ingress-wait p95=647ms——broker 偶发 send RT 尖峰时
        // 8 线程被占死、队列 64 打满 Abort、消息滞留缓冲。16 线程+队列 512 吸收尖峰。
        java.util.concurrent.ThreadPoolExecutor pool = new java.util.concurrent.ThreadPoolExecutor(
                16, 16, 60L, java.util.concurrent.TimeUnit.SECONDS,
                new java.util.concurrent.LinkedBlockingQueue<>(512),
                r -> {
                    Thread t = new Thread(r, "im-ingress-batch-flush");
                    t.setDaemon(true);
                    return t;
                },
                new java.util.concurrent.ThreadPoolExecutor.AbortPolicy());
        pool.allowCoreThreadTimeOut(true);
        this.flushExecutor = pool;
        // 5ms 固定 tick，窗口从配置活读（改 nacos 即调批粒度，无需重启）
        this.sweepTimer = java.util.concurrent.Executors.newSingleThreadScheduledExecutor(r -> {
            Thread t = new Thread(r, "im-ingress-batch-sweep");
            t.setDaemon(true);
            return t;
        });
        this.sweepTimer.scheduleAtFixedRate(this::sweepSafe, 3, 5, java.util.concurrent.TimeUnit.MILLISECONDS);
        // ch08 §12.21：路由刷新独立线程（原内联在 sweep——fetchPublishMessageQueues 偶发
        // 慢响应会卡住 sweep 单线程 → flush 全停 → ingress-wait p95 冲到 700ms+）
        this.routeRefresher = java.util.concurrent.Executors.newSingleThreadScheduledExecutor(r -> {
            Thread t = new Thread(r, "im-ingress-route-refresh");
            t.setDaemon(true);
            return t;
        });
        this.routeRefresher.scheduleWithFixedDelay(this::refreshRouteSafe, 3, 5, java.util.concurrent.TimeUnit.SECONDS);
        // 启动预热：全部 producer 实例的 topic 路由（显式队列批量发送前提；flush 路径零路由 IO）
        this.routeRefresher.schedule(() -> {
            try {
                rocketMqProducerWrap.warmupTopicRoutes(C2C_TOPIC);
                log.info("入口批量：producer 实例 topic 路由预热完成 - {}", C2C_TOPIC);
            } catch (Exception e) {
                log.warn("入口批量：路由预热异常（惰性自愈兜底）", e);
            }
        }, 2, java.util.concurrent.TimeUnit.SECONDS);
        log.info("入口MQ微批量聚合器已启动（默认 enabled={}，nacos im.rocket.producer.ingressBatch* 可调）",
                liveSettings().enabled);
    }

    @PreDestroy
    void stop() {
        if (sweepTimer != null) {
            sweepTimer.shutdownNow();
        }
        if (routeRefresher != null) {
            routeRefresher.shutdownNow();
        }
        if (flushExecutor instanceof java.util.concurrent.ThreadPoolExecutor) {
            ((java.util.concurrent.ThreadPoolExecutor) flushExecutor).shutdown();
            try {
                ((java.util.concurrent.ThreadPoolExecutor) flushExecutor)
                        .awaitTermination(3, java.util.concurrent.TimeUnit.SECONDS);
            } catch (InterruptedException ie) {
                Thread.currentThread().interrupt();
            }
        }
        int left = bufferedTotal.get();
        if (left > 0) {
            // 未 flush 的消息等同"未确认"，SDK 超时重发 + 服务端幂等兜底（与进程崩溃同语义）
            log.warn("入口批量聚合器停机，仍有 {} 条未 flush（SDK 重发兜底）", left);
        }
    }

    /**
     * 提交一条消息进入聚合。返回 true=已接收入队（结果经 onSuccess/onFailure 回调）；
     * 返回 false=未接收（未启用/路由未就绪/缓冲满），调用方走旧逐条同步路径。
     */
    public boolean submit(C2CSendMsgAO packet, Runnable onSuccess, Runnable onFailure) {
        if (packet == null || onSuccess == null || onFailure == null) {
            return false;
        }
        Settings s = settingsSupplier.get();
        if (!s.enabled || packet.getMsgId() == null) {
            return false;
        }
        List<MessageQueue> routes = routeSnapshot;
        if (routes.isEmpty()) {
            ConnectMetrics.MQ_INGRESS_DIRECT.inc();
            return false;
        }
        if (bufferedTotal.get() >= s.bufferCap) {
            ConnectMetrics.MQ_INGRESS_DIRECT.inc();
            return false;
        }
        // 与 wrap 内 MessageQueueSelector 同算式：abs(hash) % size —— 同 msgId 同队列，局部有序不变
        MessageQueue mq = routes.get(Math.abs(packet.getMsgId().hashCode() % routes.size()));
        Message message;
        try {
            // ch08压力：手写 JSON 一步构建（原 dto+wrapper 双重 hutool 反射序列化，8K 火焰图 ~8% CPU）
            message = new Message(C2C_TOPIC,
                    com.xzll.connect.util.FastJson.ingressC2CSendEventBytes(
                            ImConstant.ClusterEventTypeConstant.C2C_SEND_MSG, packet));
        } catch (Exception e) {
            log.error("入口批量：消息封装失败，回退直发 - msgId: {}", packet.getMsgId(), e);
            return false;
        }
        groups.computeIfAbsent(mq, k -> new ConcurrentLinkedQueue<>())
                .add(new PendingMsg(message, onSuccess, onFailure));
        ConnectMetrics.MQ_INGRESS_BUFFER_SIZE.set(bufferedTotal.incrementAndGet());
        return true;
    }

    /** sweep：纯内存操作（到窗逐组串行 flush）——路由刷新在独立后台线程，外部 IO 不阻塞 sweep */
    void sweep() {
        Settings s = settingsSupplier.get();
        long now = System.currentTimeMillis();
        if (now - lastFlushAt.get() < s.windowMs) {
            return;
        }
        lastFlushAt.set(now);
        for (java.util.Map.Entry<MessageQueue, ConcurrentLinkedQueue<PendingMsg>> e : groups.entrySet()) {
            ConcurrentLinkedQueue<PendingMsg> q = e.getValue();
            if (q.isEmpty()) {
                continue;
            }
            AtomicBoolean guard = inFlight.computeIfAbsent(e.getKey(), k -> new AtomicBoolean(false));
            if (!guard.compareAndSet(false, true)) {
                continue;
            }
            try {
                flushExecutor.execute(() -> drainAndSend(e.getKey(), q, guard, s.maxBatch, s.maxBytes));
            } catch (java.util.concurrent.RejectedExecutionException rex) {
                guard.set(false);
            }
        }
    }

    void refreshRouteSafe() {
        try {
            List<MessageQueue> routes = routeSupplier.get();
            if (!routes.isEmpty()) {
                routeSnapshot = routes;
            }
        } catch (Throwable t) {
            log.error("入口批量路由刷新异常（沿用上一次快照）", t);
        }
    }

    private void sweepSafe() {
        try {
            sweep();
        } catch (Throwable t) {
            log.error("入口批量 sweep 异常（消息留在缓冲，下个 tick 重试）", t);
        }
    }

    private void drainAndSend(MessageQueue mq, ConcurrentLinkedQueue<PendingMsg> q,
                              AtomicBoolean guard, int maxBatch, int maxBytes) {
        try {
            List<PendingMsg> chunk = new java.util.ArrayList<>(maxBatch);
            int bytes = 0;
            PendingMsg pm;
            while (chunk.size() < maxBatch && (pm = q.poll()) != null) {
                // 字节护栏：批次总大小计入客户端 maxMessageSize，超限则留待下批（消息不丢）
                int msgBytes = pm.message.getBody() == null ? 0 : pm.message.getBody().length;
                if (!chunk.isEmpty() && bytes + msgBytes > maxBytes) {
                    q.offer(pm);
                    bufferedTotal.incrementAndGet();
                    break;
                }
                chunk.add(pm);
                bytes += msgBytes;
            }
            if (chunk.isEmpty()) {
                return;
            }
            ConnectMetrics.MQ_INGRESS_BUFFER_SIZE.set(bufferedTotal.addAndGet(-chunk.size()));
            List<Message> msgs = new java.util.ArrayList<>(chunk.size());
            long drainedNanos = System.nanoTime();
            for (PendingMsg x : chunk) {
                x.drainedNanos = drainedNanos;
                ConnectMetrics.MQ_INGRESS_WAIT_DRAIN_MS.observe(
                        (drainedNanos - x.enqueueNanos) / 1_000_000.0);
                msgs.add(x.message);
            }
            // ch08 §12.21：异步批量——flush 线程提交即返回，结果在 broker 回调里分发；
            // send 尖峰不再占死 flush 线程（同步版实测 ingress-wait p95=905ms）
            batchSender.send(C2C_TOPIC, msgs, mq,
                    () -> deliver(chunk, mq, true),
                    err -> deliver(chunk, mq, false));
        } finally {
            guard.set(false);
            if (!q.isEmpty() && guard.compareAndSet(false, true)) {
                try {
                    flushExecutor.execute(() -> drainAndSend(mq, q, guard, maxBatch, maxBytes));
                } catch (java.util.concurrent.RejectedExecutionException rex) {
                    guard.set(false);
                }
            }
        }
    }

    /** 批量结果分发（broker 回调线程/flush 线程均可到达）：等待时长与批量指标在此观测 */
    private void deliver(List<PendingMsg> chunk, MessageQueue mq, boolean ok) {
        for (PendingMsg x : chunk) {
            ConnectMetrics.MQ_INGRESS_WAIT_SEND_MS.observe(
                    (System.nanoTime() - x.drainedNanos) / 1_000_000.0);
        }
        ConnectMetrics.MQ_INGRESS_BATCH_SIZE.observe(chunk.size());
        if (ok) {
            ConnectMetrics.MQ_INGRESS_BATCHES.labels("ok").inc();
            for (PendingMsg x : chunk) {
                safeRun(x.onSuccess);
            }
        } else {
            ConnectMetrics.MQ_INGRESS_BATCHES.labels("fail").inc();
            log.warn("入口批量 flush 失败，整批 {} 条逐条降级（500ms 重试一次→盲登记） - queue: {}",
                    chunk.size(), mq);
            for (PendingMsg x : chunk) {
                safeRun(x.onFailure);
            }
        }
    }

    private void safeRun(Runnable r) {
        try {
            r.run();
        } catch (RuntimeException re) {
            log.error("入口批量回调异常", re);
        }
    }

    private Settings liveSettings() {
        try {
            RocketMqConfig.ProducerConfig pc = rocketMqConfig.getProducer();
            if (pc == null) {
                return Settings.disabled();
            }
            Settings s = new Settings();
            s.enabled = pc.isIngressBatchEnabled();
            s.windowMs = Math.max(1, pc.getIngressBatchWindowMs());
            s.maxBatch = Math.max(1, pc.getIngressBatchMaxSize());
            s.bufferCap = Math.max(1, pc.getIngressBatchBufferCap());
            s.maxBytes = Math.max(1024, pc.getIngressBatchMaxBytes());
            return s;
        } catch (Exception e) {
            return Settings.disabled();
        }
    }
}
