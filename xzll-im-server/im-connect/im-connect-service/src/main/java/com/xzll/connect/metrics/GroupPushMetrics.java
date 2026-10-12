package com.xzll.connect.metrics;

import io.prometheus.client.Counter;
import io.prometheus.client.Histogram;

/**
 * ch08 批 F：群聊投递链路埋点（探针先行准则）。
 * 群消息广播消费者的每个关键步骤都有计数/直方图，压测时通过 /metrics 实时观察卡点。
 *
 * 指标清单：
 * - group_push_frames_total{result}          推送帧结果：ok / no_channel / inactive / write_fail
 * - group_push_broadcast_cost                单条群消息广播总耗时直方图（含会话列表批处理）
 * - group_chatlist_batch_members_total       批量会话更新提交的成员数
 * - group_chatlist_batch_runs_total          批量会话更新执行次数
 * - group_members_lookup_ms                  群分片成员查找耗时（ms 直方图）
 * - group_local_members_cache_hit_total      分片查找本地缓存命中/未命中
 */
public final class GroupPushMetrics {

    public static final Counter groupPushFrames = Counter.build()
        .name("group_push_frames_total")
        .help("Group message push frames by result.")
        .labelNames("result")
        .register();

    public static final Histogram groupPushBroadcastCost = Histogram.build()
        .name("group_push_broadcast_cost_ms")
        .help("Cost of broadcasting one group message to local members (ms).")
        .buckets(1, 5, 10, 25, 50, 100, 250, 500, 1000, 2500, 5000)
        .register();

    public static final Counter groupChatlistBatchMembers = Counter.build()
        .name("group_chatlist_batch_members_total")
        .help("Member chat-list updates submitted via RBatch.")
        .register();

    public static final Counter groupChatlistBatchRuns = Counter.build()
        .name("group_chatlist_batch_runs_total")
        .help("RBatch executions for group chat-list updates.")
        .register();

    public static final Histogram groupMembersLookupMs = Histogram.build()
        .name("group_members_lookup_ms")
        .help("Local group members shard lookup cost (ms).")
        .buckets(0.5, 1, 2, 5, 10, 25, 50, 100, 250)
        .register();

    public static final Counter groupLocalCacheHit = Counter.build()
        .name("group_local_members_cache_hit_total")
        .help("Local group members cache hits.")
        .register();

    public static final Counter groupLocalCacheMiss = Counter.build()
        .name("group_local_members_cache_miss_total")
        .help("Local group members cache misses.")
        .register();

    public static final Counter groupMqAsyncFail = Counter.build()
        .name("group_mq_async_fail_total")
        .help("Accept-first async MQ sends that failed after bounded retries.")
        .register();

    private GroupPushMetrics() {
    }
}
