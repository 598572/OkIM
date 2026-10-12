package com.xzll.connect.service.impl;

import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.connect.service.dto.C2CMsgRetryEvent;
import lombok.extern.slf4j.Slf4j;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;

/**
 * v21：内存重试队列——把"重推保险"从 Redis 搬回它该在的地方。
 *
 * 背景（10K 实测定案）：Redis 版重试记账 = 每条消息 7 次内部操作
 * （登记 Lua：EXISTS 墓碑+ZADD+HSET payload；删除 Lua：SET 墓碑+HEXISTS+ZREM+HDEL），
 * 10K msg/s 下仅此一项就吃掉 Redis 单实例 ~40% CPU，连带路由/会话元数据全部排队——
 * 这是"单实例 Redis 成为系统瓶颈"的第一大成分。
 *
 * 多实例语义论证（为什么内存版不破坏正确性）：
 * 1. 实例 A 只登记"A 自己推送的消息"；dack 由接收方连接所在实例处理——
 *    推送与 dack 天然同实例（同一接收方 Channel），登记/删除在同一进程内配对。
 * 2. 接收方在"推送后、dack 前"断线重连到实例 B：A 的条目不再被删除，
 *    走完重试阶梯后转离线消息（offLineMsg→离线表）——客户端已收到过的消息
 *    重复出现在离线补拉中，由客户端按 msgId 幂等去重（既有语义）。
 * 3. 实例崩溃：内存条目丢失=放弃该轮重推。消息本体已进 MQ（business 持久化），
 *    客户端重连后经离线表/历史拉取补齐——at-least-once 由持久层保证，
 *    不依赖重试队列的存活性。实时重试是性能优化，不是正确性依赖。
 * 4. 跨节点转发超时的"补登记歧义"：原 Redis 墓碑防的是这种双推；
 *    内存版各实例条目天然隔离，极端场景双推由客户端 msgId 幂等兜底（同原有保证）。
 *
 * 容量与背压：index 达 capacity 时 offer 返回 false，调用方退化为"仅推送不登记"
 * （dack 缺失转离线兜底路径仍在），绝不无限膨胀。
 */
@Slf4j
public class InMemoryRetryQueue {

    /** 一条待重推条目：事件（含 retryCount）+ 原始包（重推时直接序列化发送，免解压） */
    public static final class Entry {
        public final String msgId;
        public final C2CMsgRetryEvent event;
        public final C2CSendMsgAO packet;
        volatile long executeTimeMs;
        /** 认领守卫：scan 线程 CAS 占用，防同一批内重复认领 */
        final AtomicLong claimedAt = new AtomicLong(0);

        Entry(String msgId, C2CMsgRetryEvent event, C2CSendMsgAO packet, long executeTimeMs) {
            this.msgId = msgId;
            this.event = event;
            this.packet = packet;
            this.executeTimeMs = executeTimeMs;
        }
    }

    private final ConcurrentHashMap<String, Entry> index = new ConcurrentHashMap<>();
    private final AtomicInteger size = new AtomicInteger();
    private final int capacity;

    public InMemoryRetryQueue(int capacity) {
        this.capacity = capacity;
    }

    public int size() {
        return size.get();
    }

    public int capacity() {
        return capacity;
    }

    /**
     * 登记一条待重推条目。返回 false 表示队列满（调用方退化为仅推送不登记）。
     * 同一 msgId 重复登记（SDK 重发幂等窗口）返回 true 但不重复入队。
     */
    public boolean offer(String msgId, C2CMsgRetryEvent event, C2CSendMsgAO packet, long executeTimeMs) {
        Entry fresh = new Entry(msgId, event, packet, executeTimeMs);
        Entry prev = index.putIfAbsent(msgId, fresh);
        if (prev != null) {
            return true; // 已登记（并发/重发幂等），视为成功
        }
        if (size.incrementAndGet() > capacity) {
            index.remove(msgId, fresh);
            size.decrementAndGet();
            return false;
        }
        return true;
    }

    /**
     * dack 到达：O(1) 移除。返回被移除的条目（null=不存在，已被认领或从未登记）。
     */
    public Entry remove(String msgId) {
        Entry e = index.remove(msgId);
        if (e != null) {
            size.decrementAndGet();
        }
        return e;
    }

    /**
     * 认领所有到期条目（executeTimeMs <= now，最多 limit 条）。
     * 认领即从 index 移除（与 Redis 版"认领即 ZREM"语义一致）：
     * dack 与扫描并发时，谁先 remove 谁赢，另一方拿到 null——不产生幽灵条目。
     */
    public List<Entry> claimDue(long now, int limit) {
        List<Entry> due = new ArrayList<>();
        if (index.isEmpty()) {
            return due;
        }
        for (java.util.Map.Entry<String, Entry> e : index.entrySet()) {
            if (due.size() >= limit) {
                break;
            }
            Entry entry = e.getValue();
            if (entry.executeTimeMs > now) {
                continue;
            }
            // CAS 认领：并发扫描/重复到期只有一个赢家
            long ts = System.nanoTime();
            if (!entry.claimedAt.compareAndSet(0, ts)) {
                continue;
            }
            if (index.remove(entry.msgId, entry)) {
                size.decrementAndGet();
                due.add(entry);
            }
        }
        return due;
    }

    /** 重推失败后的再登记（下一级延迟）。直接覆盖放入，不占新容量坑位语义同 offer。 */
    public void requeue(Entry entry, long nextExecuteTimeMs) {
        entry.executeTimeMs = nextExecuteTimeMs;
        entry.claimedAt.set(0);
        index.put(entry.msgId, entry);
        size.incrementAndGet();
    }
}
