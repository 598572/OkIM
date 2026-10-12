package com.xzll.business.metrics;

import com.xzll.common.grpc.ElegantGrpcMessageServiceImpl;
import jakarta.annotation.PostConstruct;
import jakarta.annotation.PreDestroy;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.LongAdder;

/**
 * ch08批A(A3)：C2C 消费耗时与 gRPC 推送池水位采样观测。
 *
 * 背景：business 无 Prometheus 暴露端点（仅 im-connect 有 HTTPServer 通道），逐条耗时日志已降 DEBUG（P01），
 * 故以 30s 采样聚合日志承载聚合口径，替代被降级的逐条日志；指标键均为常量，无无界标签。
 */
@Slf4j
@Component
public class C2CConsumeMetrics {

    /** 消费事件计数（窗口内重置） */
    private final LongAdder windowCount = new LongAdder();
    /** 消费耗时累计（窗口内重置，纳秒） */
    private final LongAdder windowTotalNanos = new LongAdder();
    /** 窗口内最大耗时（毫秒） */
    private final AtomicLong windowMaxMillis = new AtomicLong(0);

    /** 声明周期累计（长期口径，观察水位用） */
    private final LongAdder totalCount = new LongAdder();

    /** 真实落库文档数（BulkWriteResult.insertedCount 累计，窗口重置；落库核对证据源） */
    private static final LongAdder insertedDocs = new LongAdder();

    private ScheduledExecutorService sampler;

    public void record(long costNanos) {
        windowCount.increment();
        windowTotalNanos.add(costNanos);
        totalCount.increment();
        long millis = TimeUnit.NANOSECONDS.toMillis(costNanos);
        windowMaxMillis.accumulateAndGet(millis, Math::max);
    }

    public long getTotalCount() {
        return totalCount.sum();
    }

    /** 批量落库成功数上报（execute() 返回的 insertedCount） */
    public static void recordInserted(long n) {
        if (n > 0) {
            insertedDocs.add(n);
        }
    }

    public long getTotalInserted() {
        return insertedDocs.sum();
    }

    @PostConstruct
    public void start() {
        sampler = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread t = new Thread(r, "c2c-consume-metrics-sampler");
            t.setDaemon(true);
            return t;
        });
        sampler.scheduleAtFixedRate(this::sample, 30, 30, TimeUnit.SECONDS);
    }

    @PreDestroy
    public void stop() {
        if (sampler != null) {
            sampler.shutdownNow();
        }
    }

    // 包级可见以便单测断言窗口聚合语义
    void sample() {
        try {
            long count = windowCount.sumThenReset();
            long totalNanos = windowTotalNanos.sumThenReset();
            long maxMillis = windowMaxMillis.getAndSet(0);
            long inserted = insertedDocs.sumThenReset();
            long avgMillis = count > 0 ? TimeUnit.NANOSECONDS.toMillis(totalNanos / count) : 0;

            // v22f：分段计时汇总——消费路径各段（decode/dup/水位/insert/同步MQ/ack更新/ack推送）
            // 的窗口内次数与总耗时。定位"消费追不上生产"的串行段；零流量段自动消失不刷屏。
            java.util.List<String> segLines = new java.util.ArrayList<>();
            for (java.util.Map.Entry<String, LongAdder> en : SEG_NANOS.entrySet()) {
                long nanos = en.getValue().sumThenReset();
                long n = SEG_COUNT.getOrDefault(en.getKey(), new LongAdder()).sumThenReset();
                if (n > 0) {
                    segLines.add(String.format("%s:%d次/%.1fms均/%.0fms总",
                            en.getKey(), n, nanos / (double) n / 1_000_000.0, nanos / 1_000_000.0));
                }
            }
            if (!segLines.isEmpty()) {
                log.info("[C2C消费分段] 30s窗口: {}", String.join(" | ", segLines));
            }

            // 零流量时输出一行低水位心跳，避免"没有指标"与"没有采样"混淆；降为 DEBUG 防止空转刷屏
            if (count == 0) {
                log.debug("[C2C消费采样] 30s窗口无消费事件, 累计消费数: {}", totalCount.sum());
            } else {
                log.info("[C2C消费采样] 30s窗口: 消费数={}, 吞吐≈{}/s, 真实落库数={}, 落库≈{}/s, 平均耗时={}ms, 最大耗时={}ms, 累计消费数={}, gRPC推送池: 队列={}, 活跃线程={}",
                        count, count / 30, inserted, inserted / 30, avgMillis, maxMillis, totalCount.sum(),
                        ElegantGrpcMessageServiceImpl.getGrpcExecutorQueueSize(),
                        ElegantGrpcMessageServiceImpl.getGrpcExecutorActiveCount());
            }
        } catch (Exception e) {
            log.warn("[C2C消费采样] 采样异常: {}", e.getMessage());
        }
    }

    // ===== v22f：分段计时（静态：跨 service/handler 层零传参打点）=====
    private static final java.util.concurrent.ConcurrentHashMap<String, LongAdder> SEG_NANOS =
            new java.util.concurrent.ConcurrentHashMap<>();
    private static final java.util.concurrent.ConcurrentHashMap<String, LongAdder> SEG_COUNT =
            new java.util.concurrent.ConcurrentHashMap<>();

    /** 分段起点：返回 System.nanoTime()（独立方法便于语义化） */
    public static long segStart() {
        return System.nanoTime();
    }

    /** 分段结束：累计到同名段（线程安全，窗口内求和） */
    public static void segEnd(String name, long startNanos) {
        try {
            SEG_NANOS.computeIfAbsent(name, k -> new LongAdder()).add(System.nanoTime() - startNanos);
            SEG_COUNT.computeIfAbsent(name, k -> new LongAdder()).increment();
        } catch (Exception ignored) {
            // 观测打点绝不影响主流程
        }
    }
}
