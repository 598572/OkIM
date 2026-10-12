package com.xzll.connect.cluster.mq;

import jakarta.annotation.PostConstruct;
import jakarta.annotation.PreDestroy;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

/**
 * ch08 §12.21：按接收方分条的投递执行器（保序 + 并行兼得）。
 *
 * 背景：推送回调并行到 mqcb 池后，同接收方的消息不再按序投递
 * （双发 5K 实测 reorder 1.8%、8K 9.3% + dup 1.5%）。
 * 条带化 = 128 条单线程执行器，按 toUserId 哈希选条：
 * 同接收方的 routeAndDeliver→登记→推送全链在**同一条带内严格 FIFO**
 * （顺序等价于原单线程 flusher），条带间 128 路并行。
 *
 * 容量：单条带吞吐 ≥ 数千任务/s（任务为 μs-ms 级），64 条带远超 10-20K msg/s 目标。
 * 队列有界（2000/条带）：满则提交线程直跑（罕见回退，保消息不丢，可能局部乱序——
 * 与 overflow bypass 同等暴露面）。
 */
@Slf4j
@Component
public class DeliveryStripeExecutor {

    private static final int STRIPES = 128;
    private static final int STRIPE_QUEUE_CAP = 8000;

    private final ExecutorService[] stripes = new ExecutorService[STRIPES];

    @PostConstruct
    public void start() {
        for (int i = 0; i < STRIPES; i++) {
            final int idx = i;
            stripes[i] = new ThreadPoolExecutor(1, 1, 60L, TimeUnit.SECONDS,
                    new LinkedBlockingQueue<>(STRIPE_QUEUE_CAP),
                    r -> {
                        Thread t = new Thread(r, "c2c-delivery-stripe-" + idx);
                        t.setDaemon(true);
                        return t;
                    },
                    new ThreadPoolExecutor.AbortPolicy());
            ((ThreadPoolExecutor) stripes[i]).allowCoreThreadTimeOut(true);
        }
        log.info("投递条带执行器已启动：{} 条单线程条带，队列 {}/条带", STRIPES, STRIPE_QUEUE_CAP);
    }

    @PreDestroy
    public void stop() {
        for (ExecutorService s : stripes) {
            s.shutdown();
        }
        for (ExecutorService s : stripes) {
            try {
                if (!s.awaitTermination(3, TimeUnit.SECONDS)) {
                    s.shutdownNow();
                }
            } catch (InterruptedException ie) {
                Thread.currentThread().interrupt();
                s.shutdownNow();
            }
        }
    }

    /** 按业务 key（toUserId）选条提交；条带满则当前线程直跑（保执行，让出严格序） */
    public void execute(Object key, Runnable r) {
        executeByHash(key == null ? 0 : key.hashCode(), r);
    }

    /** 按 key 哈希提交（登记回调场景：PendingAdd 持有 stripeKey 而非 key 对象） */
    public void executeByHash(int keyHash, Runnable r) {
        int idx = Math.floorMod(keyHash, STRIPES);
        try {
            stripes[idx].execute(r);
        } catch (RejectedExecutionException rex) {
            r.run();
        }
    }
}
