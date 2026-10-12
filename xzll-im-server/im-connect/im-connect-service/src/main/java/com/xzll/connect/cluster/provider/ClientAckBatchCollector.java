package com.xzll.connect.cluster.provider;

import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.request.C2CReceivedMsgAckAO;
import com.xzll.common.rocketmq.ClusterEvent;
import cn.hutool.json.JSONUtil;
import jakarta.annotation.PostConstruct;
import jakarta.annotation.PreDestroy;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

import jakarta.annotation.Resource;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Executors;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;

/**
 * 客户端 ACK 批量聚合器（ch08万级QPS）。
 * <p>
 * 背景：每条客户端 ACK 单独发一条 MQ 事件，1 万 msg/s 时 dack 事件与消息事件 1:1，
 * 消费/Mongo/推送整条链路事件量翻倍。本组件将窗口内（默认 20ms/批，上限 500 条）的
 * ACK 聚合为一条 {@code C2C_CLIENT_RECEIVED_ACK_BATCH} 事件入队，business 侧循环处理。
 * <p>
 * 语义（ch08修复后）：调用方先删重试条目再 offer——dack 即送达凭证，删除不依赖入批结果；
 * offer 满仅丢业务侧回执。批量入队走异步，失败/不确定时原批重缓冲（at-least-once，幂等消费）。
 */
@Slf4j
@Component
public class ClientAckBatchCollector {

    /** 单批最大条数：防止极端积压下单事件过大（4MB producer 上限） */
    static final int MAX_BATCH = 500;
    /** 队列上限：超过即拒收（调用方保留重试队列数据，与旧失败语义一致） */
    static final int MAX_QUEUE = 20_000;
    /** flush 周期（ms）：额外引入的回执延迟上限 */
    static final long FLUSH_INTERVAL_MS = 20;

    private final LinkedBlockingQueue<C2CReceivedMsgAckAO> buffer = new LinkedBlockingQueue<>(MAX_QUEUE);

    @Resource
    private C2CMsgProvider c2CMsgProvider;

    private ScheduledExecutorService flusher;

    /** 纯函数：从队列批量取出（最多 max 条）。静态便于单测。 */
    static List<C2CReceivedMsgAckAO> drain(LinkedBlockingQueue<C2CReceivedMsgAckAO> queue, int max) {
        List<C2CReceivedMsgAckAO> out = new ArrayList<>(Math.min(max, 16));
        queue.drainTo(out, max);
        return out;
    }

    /** 纯函数：构造批量事件。静态便于单测。 */
    static ClusterEvent buildBatchEvent(List<C2CReceivedMsgAckAO> batch) {
        ClusterEvent event = new ClusterEvent();
        event.setData(JSONUtil.toJsonStr(batch));
        event.setClusterEventType(ImConstant.ClusterEventTypeConstant.C2C_CLIENT_RECEIVED_ACK_BATCH);
        return event;
    }

    /**
     * 入队一条客户端 ACK。返回 false 表示队列已满（调用方仅丢业务侧回执，重试条目已先行删除）。
     */
    public boolean offer(C2CReceivedMsgAckAO dto) {
        return buffer.offer(dto);
    }

    /** 单测/运维用：当前缓冲条数。 */
    public int buffered() {
        return buffer.size();
    }

    /** 执行一次 flush（flusher 周期调用；也可手动触发）。返回本批条数。 */
    public int flushOnce() {
        List<C2CReceivedMsgAckAO> batch = drain(buffer, MAX_BATCH);
        if (batch.isEmpty()) {
            return 0;
        }
        // ch08修复：异步入队。flusher 单线程 + 同步发送（超时最长 10s）一旦遭遇 broker 抖动，
        // 排空速率跌破入队速率 → 20k 缓冲打满 → dack 被拒收 → 重试条目删除被跳过 → 到期重推风暴。
        // 失败/不确定 → 原批重缓冲（at-least-once；business 侧按 msgId 幂等），缓冲满则丢弃计数。
        boolean submitted = c2CMsgProvider.sendClientAckBatchAsync(buildBatchEvent(batch), reason -> rebuffer(batch));
        if (!submitted) {
            rebuffer(batch);
        }
        return batch.size();
    }

    /**
     * 发送失败/不确定的原批回插缓冲（回调线程调用，LinkedBlockingQueue 线程安全）。
     * 缓冲满则丢弃：客户端已收到消息（dack 已达），仅业务侧送达回执丢失，幂等可容忍。
     */
    private void rebuffer(List<C2CReceivedMsgAckAO> batch) {
        int dropped = 0;
        for (C2CReceivedMsgAckAO ao : batch) {
            if (!buffer.offer(ao)) {
                dropped++;
            }
        }
        if (dropped > 0) {
            log.error("ACK回执重缓冲溢出丢弃（重试条目已删，不会重推；仅丢业务侧回执）: dropped={}/{}",
                dropped, batch.size());
        }
    }

    @PostConstruct
    public void start() {
        flusher = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread t = new Thread(r, "client-ack-batch-flusher");
            t.setDaemon(true);
            return t;
        });
        flusher.scheduleWithFixedDelay(this::flushOnce, FLUSH_INTERVAL_MS, FLUSH_INTERVAL_MS, TimeUnit.MILLISECONDS);
    }

    @PreDestroy
    public void stop() {
        if (flusher != null) {
            flusher.shutdownNow();
        }
        // 停机前把余量发出去（尽力而为）
        try {
            while (flushOnce() > 0) {
                // drain until empty
            }
        } catch (Exception e) {
            log.warn("停机 flush 异常: {}", e.getMessage());
        }
    }
}
