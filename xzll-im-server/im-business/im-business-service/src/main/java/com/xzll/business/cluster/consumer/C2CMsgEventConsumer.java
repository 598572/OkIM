package com.xzll.business.cluster.consumer;

import cn.hutool.json.JSONUtil;
import com.xzll.business.config.nacos.RocketMqConfig;
import com.xzll.business.handler.c2c.C2CClientWithdrawMsgHandler;
import com.xzll.business.handler.c2c.C2CSendMsgHandler;
import com.xzll.business.handler.c2c.C2CClientReceivedAckMsgHandler;
import com.xzll.business.handler.c2c.C2COffLineMsgHandler;
import com.xzll.business.handler.C2CMsgReadStatusHandler;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.common.pojo.request.C2CReceivedMsgAckAO;
import com.xzll.common.pojo.request.C2COffLineMsgAO;
import com.xzll.common.pojo.request.C2CWithdrawMsgAO;
import com.xzll.common.pojo.request.ReadReceiptAO;
import com.xzll.common.rocketmq.RocketMQConcurrentlyConsumerListener;
import lombok.extern.slf4j.Slf4j;
import org.apache.rocketmq.client.consumer.DefaultMQPushConsumer;
import org.apache.rocketmq.client.exception.MQClientException;
import org.apache.rocketmq.client.consumer.listener.ConsumeConcurrentlyStatus;
import org.apache.rocketmq.common.consumer.ConsumeFromWhere;
import org.springframework.beans.factory.InitializingBean;
import org.springframework.stereotype.Component;

import jakarta.annotation.Resource;
import java.util.List;
import java.util.Objects;

/**
 * @Author: hzz
 * @Date: 2023/3/1 11:25:10
 * @Description: 单聊消息消费方 - 使用独立的Consumer实例
 * 此消费者为并发消费（CH08 根因修复：原顺序消费把消费并发钉死在 topic queue 数，
 * 实测 300-400 msg/s 饱和断崖；发送路由按 msgId 全局唯一散列，会话内消息本就无跨队列顺序保证。
 * 插入/更新竞态由 ImC2CMsgRecordMongoServiceImpl 的守卫逻辑处理）
 */
@Slf4j
@Component
public class C2CMsgEventConsumer implements InitializingBean {

    private static final String TAG = "[C2C消息消费者]";
    private static final String C2C_TOPIC = ImConstant.TopicConstant.XZLL_C2CMSG_TOPIC;
    private static final String CONSUMER_GROUP = "C2C_MSG_CONSUMER_GROUP";

    // ch08压力(2026-09-13 深夜)：ACK 修复重发改走本机延迟轮，禁止回灌 MQ。
    // 实测（r2k-nginx-v5）：5s 延迟重发在稳态期与 dack miss 形成自维持循环——60s 内产出
    // 10 万条修复事件+15.8 万孤儿丢弃，840K 积压把 send 事件（insert 载体）挤出消费队列，
    // insert 停摆 → 更多 miss → 更多修复。本机调度后 MQ 只承载 send + connect 原生 dack 批。
    private static final int ACK_REPAIR_DELAY_SECONDS = 5;
    // v22e：在飞上限 20 万 → 500——实测 insert 积压深时（dack 滞后数分钟）修复 100% 必 miss，
    // 20 万在飞任务以 ~9K/s 空转打 Mongo update 命令（占用半个消费容量，v26 实测 Mongo update
    // 峰值 9.4K/s 而排空期 insert 可达 10.5K/s 的差值即此）。修只对"毫秒级瞬时反转"有意义，
    // 500 在飞（≈100 次/s 重试）足够救回浅积压；深层一律丢弃由离线补拉兜底。
    private static final int ACK_REPAIR_PENDING_CAP = 500;
    /** 修复延迟秒数（测试钩子可调大避免定时器真实触发） */
    static volatile long ackRepairDelaySeconds = ACK_REPAIR_DELAY_SECONDS;
    private static final java.util.concurrent.atomic.AtomicInteger ACK_REPAIR_PENDING =            new java.util.concurrent.atomic.AtomicInteger();
    // v22b：修复放弃聚合（insert 积压深时整批放弃，限速 1s 一条日志——替代原逐条 warn 洪峰）
    private static final java.util.concurrent.atomic.LongAdder ACK_REPAIR_SCHED_COUNT =
            new java.util.concurrent.atomic.LongAdder();
    private static final java.util.concurrent.atomic.LongAdder ACK_REPAIR_DROP_COUNT =
            new java.util.concurrent.atomic.LongAdder();
    private static volatile long ACK_REPAIR_DROP_LAST_LOG_MS = 0;
    private static final java.util.concurrent.ScheduledExecutorService ACK_REPAIR_SCHEDULER =
            new java.util.concurrent.ScheduledThreadPoolExecutor(2, r -> {
                Thread t = new Thread(r, "ack-repair-local");
                t.setDaemon(true);
                return t;
            });

    // 消费构成计数（send vs ack）：稳态期 send 饥饿的直接观测口
    private static final java.util.concurrent.atomic.LongAdder WINDOW_SEND_EVENTS =
            new java.util.concurrent.atomic.LongAdder();
    private static final java.util.concurrent.atomic.LongAdder WINDOW_ACK_EVENTS =
            new java.util.concurrent.atomic.LongAdder();
    private static volatile long compositionLastLogMs = System.currentTimeMillis();

    /** 修复重发挂起数（观测/测试口） */
    static int ackRepairPending() {
        return ACK_REPAIR_PENDING.get();
    }


    @Resource
    private RocketMqConfig rocketMqConfig;
    
    @Resource
    private C2CSendMsgHandler c2CSendMsgHandler;
    @Resource
    private C2COffLineMsgHandler c2COffLineMsgHandler;
    @Resource
    private C2CClientReceivedAckMsgHandler c2CClientReceivedAckMsgHandler;
    @Resource
    private C2CClientWithdrawMsgHandler c2CClientWithdrawMsgHandler;
    @Resource
    private C2CMsgReadStatusHandler c2CMsgReadStatusHandler;
    @Resource
    private com.xzll.business.metrics.C2CConsumeMetrics c2CConsumeMetrics;

    @Resource
    private com.xzll.business.cluster.mq.RocketMqProducerWrap rocketMqProducerWrap;

    // v22：批量 ACK 更新走 recordService 的 bulkWrite 路径（与 handler 内单条路径同源语义）
    @org.springframework.beans.factory.annotation.Autowired(required = false)
    private com.xzll.business.service.ImC2CMsgRecordService imC2CMsgRecordService;

    private DefaultMQPushConsumer consumer;

    /**
     * 初始化独立的Consumer实例，使用并发消费模式（CH08 根因修复）
     */
    @Override
    public void afterPropertiesSet() throws Exception {
        // 创建独立的Consumer实例，使用独立的Consumer Group
        consumer = new DefaultMQPushConsumer(CONSUMER_GROUP);
        consumer.setNamesrvAddr(rocketMqConfig.getServerAddr());
        
        // 使用配置中心的消费者配置
        RocketMqConfig.ConsumerConfig consumerConfig = rocketMqConfig.getConsumer();
        if (consumerConfig != null) {
            consumer.setConsumeThreadMin(consumerConfig.getConsumeThreadMin());
            consumer.setConsumeThreadMax(consumerConfig.getConsumeThreadMax());
            consumer.setMaxReconsumeTimes(consumerConfig.getMaxReconsumeTimes());
            consumer.setConsumeMessageBatchMaxSize(consumerConfig.getConsumeMessageBatchMaxSize());
            // v22：拉取批量（默认 32 会卡住交付批量 → insertMany 小批量）；0=不覆盖
            if (consumerConfig.getPullBatchSize() > 0) {
                consumer.setPullBatchSize(consumerConfig.getPullBatchSize());
            }
            // v22d：并发度旋钮——在飞阈值与位点跨度必须随批量同步放大（详见 ConsumerConfig 注释）
            if (consumerConfig.getPullThresholdForQueue() > 0) {
                consumer.setPullThresholdForQueue(consumerConfig.getPullThresholdForQueue());
            }
            if (consumerConfig.getConsumeConcurrentlyMaxSpan() > 0) {
                consumer.setConsumeConcurrentlyMaxSpan(consumerConfig.getConsumeConcurrentlyMaxSpan());
            }
            consumer.setConsumeTimeout(consumerConfig.getConsumeTimeout());
        }
        consumer.setConsumeFromWhere(ConsumeFromWhere.CONSUME_FROM_LAST_OFFSET);
//        consumer.setConsumeTimestamp("20251111000000"); // 格式：yyyyMMddHHmmss


        try {
            // 订阅C2C消息Topic
            consumer.subscribe(C2C_TOPIC, "*");
            log.info("{}订阅Topic成功: {}", TAG, C2C_TOPIC);
            
            // 注册并发消息监听器（CH08 根因修复：顺序消费把并发钉死在 topic queue 数 ≈ 300-500 msg/s；
            // 发送路由 balance key=msgId 全局唯一，同会话消息本就散布不同 queue，顺序保证从未生效。
            // 插入/更新竞态由 Mongo 层守卫处理：状态更新先于插入时进程内自旋等待，超限转 RECONSUME_LATER）
            // ch08 v21：注册支持批量交付的监听器（整批 List<ClusterEvent> → 批量落库）
            consumer.registerMessageListener(new RocketMQConcurrentlyConsumerListener(this::handleEvent) {
                @Override
                public boolean supportsBatchConsumption() {
                    return true;
                }

                @Override
                public ConsumeConcurrentlyStatus handleEventBatchEvents(String topicName, java.util.List<com.xzll.common.rocketmq.ClusterEvent> events) {
                    C2CMsgEventConsumer.this.handleEventBatch(topicName, events);
                    return ConsumeConcurrentlyStatus.CONSUME_SUCCESS;
                }
            });

            // 启动Consumer
            consumer.start();
            log.info("{}初始化完成，开始监听主题: {}, Consumer Group: {}, 消费模式: 并发消费",
                TAG, C2C_TOPIC, CONSUMER_GROUP);
            
        } catch (MQClientException e) {
            log.error("{}初始化失败", TAG, e);
            throw e;
        }
    }

    /**
     * 处理C2C消息事件（并发消费）
     */
    public void handleEvent(String topicName, com.xzll.common.rocketmq.ClusterEvent clusterEvent) {
        // ch08批A(A3)：聚合口径埋点（逐条日志已降 DEBUG）
        long __start = System.nanoTime();
        try {
            doHandleEvent(topicName, clusterEvent);
        } finally {
            c2CConsumeMetrics.record(System.nanoTime() - __start);
        }
    }

    /**
     * ch08 v21：批量消费入口——RocketMQ 整批交付（上限=nacos consumeMessageBatchMaxSize，
     * 天然自适应：低流量小批/高流量大批）。仅 C2C_SEND_MSG 走聚合落库，其余类型逐条复用原语义。
     */
    public boolean supportsBatchConsumption() {
        return true;
    }

    public void handleEventBatch(String topicName, java.util.List<com.xzll.common.rocketmq.ClusterEvent> events) {
        long __start = System.nanoTime();
        java.util.List<com.xzll.common.rocketmq.ClusterEvent> c2cSends = new java.util.ArrayList<>(events.size());
        try {
            for (com.xzll.common.rocketmq.ClusterEvent event : events) {
                if (event.getClusterEventType() != null
                        && ImConstant.ClusterEventTypeConstant.C2C_SEND_MSG == event.getClusterEventType()) {
                    c2cSends.add(event);
                } else {
                    WINDOW_ACK_EVENTS.increment();
                    handleEvent(topicName, event);
                }
            }
            WINDOW_SEND_EVENTS.add(c2cSends.size());
            maybeLogComposition();
            if (!c2cSends.isEmpty()) {
                java.util.List<C2CSendMsgAO> dtos = new java.util.ArrayList<>(c2cSends.size());
                long __decode = com.xzll.business.metrics.C2CConsumeMetrics.segStart();
                for (com.xzll.common.rocketmq.ClusterEvent event : c2cSends) {
                    C2CSendMsgAO dto = JSONUtil.toBean(event.getData(), C2CSendMsgAO.class);
                    if (dto != null) {
                        dtos.add(dto);
                    } else {
                        log.error("{}批量解码C2CSendMsgAO为null，跳过", TAG);
                    }
                }
                com.xzll.business.metrics.C2CConsumeMetrics.segEnd("decode", __decode);
                if (!dtos.isEmpty()) {
                    c2CSendMsgHandler.sendC2CMsgDealBatch(dtos);
                }
            }
        } finally {
            // 聚合埋点：整批耗时均摊到每条（窗口口径）
            long avg = System.nanoTime() - __start;
            for (int i = 0; i < events.size(); i++) {
                c2CConsumeMetrics.record(avg / Math.max(1, events.size()));
            }
        }
    }

    /**
     * ch08压力：本机延迟修复——dack 早于 insert 到达时，等 5s 由本机线程重试；
     * 仍 miss（孤儿，消息确认不会落库：轮次中断/接收端离线残留）即丢弃，终止放大链。
     */
    private void scheduleLocalAckRepair(C2CReceivedMsgAckAO ack) {
        if (ACK_REPAIR_PENDING.incrementAndGet() > ACK_REPAIR_PENDING_CAP) {
            ACK_REPAIR_PENDING.decrementAndGet();
            log.warn("ACK修复挂起超限({})，丢弃: msgId={}", ACK_REPAIR_PENDING_CAP, ack.getMsgId());
            return;
        }
        ACK_REPAIR_SCHEDULER.schedule(() -> {
            try {
                c2CClientReceivedAckMsgHandler.clientReceivedAckMsgDeal(ack);
            } catch (com.xzll.business.exception.MsgNotInsertedException e) {
                logOrphanDrop("本机修复", ack.getMsgId(), ack.getChatId());
            } catch (Exception e) {
                log.warn("ACK本机修复失败(丢弃): msgId={}, err={}", ack.getMsgId(), e.getMessage());
            } finally {
                ACK_REPAIR_PENDING.decrementAndGet();
            }
        }, ackRepairDelaySeconds, java.util.concurrent.TimeUnit.SECONDS);
    }

    /** 消费构成 30s 心跳：send 与 ack 事件配比——send 掉底即 insert 饥饿报警 */
    private void maybeLogComposition() {
        long now = System.currentTimeMillis();
        if (now - compositionLastLogMs < 30_000) {
            return;
        }
        compositionLastLogMs = now;
        long send = WINDOW_SEND_EVENTS.sumThenReset();
        long ack = WINDOW_ACK_EVENTS.sumThenReset();
        log.info("{}消费构成30s: send={}, ack={}, ackRepairPending={}", TAG, send, ack, ACK_REPAIR_PENDING.get());
    }

    // ch08压力：孤儿丢弃限速日志——风暴期实测 2500 行/s 的 WARN 本身就是开销，1s 聚合一条
    private static final java.util.concurrent.atomic.LongAdder ORPHAN_DROP_COUNT =
            new java.util.concurrent.atomic.LongAdder();
    private static volatile long orphanLastLogMs = 0;

    private void logOrphanDrop(String kind, String msgId, String chatId) {
        ORPHAN_DROP_COUNT.increment();
        long now = System.currentTimeMillis();
        if (now - orphanLastLogMs >= 1000) {
            orphanLastLogMs = now;
            log.warn("{}累计孤儿丢弃={}，本条 msgId={}, chatId={}", TAG, ORPHAN_DROP_COUNT.sum(), msgId, chatId);
        }
    }

    private void doHandleEvent(String topicName, com.xzll.common.rocketmq.ClusterEvent clusterEvent) {
        Integer clusterEventType = clusterEvent.getClusterEventType();
        if (Objects.isNull(clusterEventType)) {
            log.error("缺少必填参数clusterEventType，不处理，请检查消息发送方");
            return;
        }
        switch (clusterEventType) {
            case ImConstant.ClusterEventTypeConstant.C2C_SEND_MSG:
                C2CSendMsgAO c2CMsgRequestDto = JSONUtil.toBean(clusterEvent.getData(), C2CSendMsgAO.class);
                c2CSendMsgHandler.sendC2CMsgDeal(c2CMsgRequestDto);
                return;
            case ImConstant.ClusterEventTypeConstant.C2C_OFF_LINE_MSG:
                C2COffLineMsgAO c2COffLineMsgAo = JSONUtil.toBean(clusterEvent.getData(), C2COffLineMsgAO.class);
                //接传递C2COffLineMsgAO，离线消息处理应该更新状态而不是保存新消息
                c2COffLineMsgHandler.sendC2CMsgDeal(c2COffLineMsgAo);
                return;
            case ImConstant.ClusterEventTypeConstant.C2C_CLIENT_RECEIVED_ACK_MSG:
                // ch08压力(2026-09-13)：带 repairCount 预算的 ack 再 miss = 孤儿，丢弃终止
                // RECONSUME_LATER 放大链；无预算标签的单条事件维持原语义（转 RECONSUME_LATER，16 次封顶进 DLQ）
                C2CReceivedMsgAckAO c2CReceivedMsgAckAo = JSONUtil.toBean(clusterEvent.getData(), C2CReceivedMsgAckAO.class);
                try {
                    c2CClientReceivedAckMsgHandler.clientReceivedAckMsgDeal(c2CReceivedMsgAckAo);
                } catch (com.xzll.business.exception.MsgNotInsertedException e) {
                    if (c2CReceivedMsgAckAo != null && c2CReceivedMsgAckAo.getRepairCount() != null && c2CReceivedMsgAckAo.getRepairCount() > 0) {
                        logOrphanDrop("单条", c2CReceivedMsgAckAo.getMsgId(), c2CReceivedMsgAckAo.getChatId());
                    } else {
                        throw e;
                    }
                }
                return;
            case ImConstant.ClusterEventTypeConstant.C2C_CLIENT_RECEIVED_ACK_BATCH:
                // ch08万级QPS：connect 侧聚合的 ACK 批量事件，逐条复用既有处理语义。
                // 批量事件与消息事件分片键不同，存在"先于插入被消费"的顺序反转：
                // 单项 MsgNotInsertedException 时隔离并按原 msgId 作分片键重发单条事件
                // （同 key = 同队列，落在发送事件之后，恢复与旧逐条路径等价的顺序保证）。
                // ch08压力(2026-09-13)：重发加预算——repairCount 已 ≥1 的 ack 再次 miss 即孤儿
                // （消息永不落库：轮次中断/接收端离线残留），丢弃处理；否则孤儿 ack 在
                // RECONSUME_LATER 链上放大 ~17 次/条，实测 3 分钟注入百万级僵尸（r2k-nginx-v2 后）。
                List<C2CReceivedMsgAckAO> ackBatch = JSONUtil.toList(clusterEvent.getData(), C2CReceivedMsgAckAO.class);
                if (ackBatch != null && !ackBatch.isEmpty()) {
                    // v22：批量路径——一次存在性查询 + 一次 bulkWrite 替代逐条 updateFirst
                    // （10K/s dack 下每 ack 一次往返占满消费线程，是"消费追不上生产"的第二大成分）。
                    // 旧版已读 ACK（status=4，水位线机制已处理）在此过滤，语义同单条 handler 早退。
                    List<C2CReceivedMsgAckAO> toUpdate = new java.util.ArrayList<>(ackBatch.size());
                    for (C2CReceivedMsgAckAO ack : ackBatch) {
                        if (ack == null) {
                            continue;
                        }
                        if (ack.getMsgStatus() != null
                                && com.xzll.common.constant.MsgStatusEnum.MsgStatus.READED.getCode() == ack.getMsgStatus()) {
                            continue;
                        }
                        toUpdate.add(ack);
                    }
                    List<C2CReceivedMsgAckAO> notInserted = new java.util.ArrayList<>();
                    if (!toUpdate.isEmpty()) {
                        if (imC2CMsgRecordService == null) {
                            log.warn("批量ACK：MongoDB服务未启用，跳过状态更新（仅适用于开发环境）");
                        } else {
                            long __ackBulk = com.xzll.business.metrics.C2CConsumeMetrics.segStart();
                            try {
                                notInserted = imC2CMsgRecordService.batchUpdateC2CMsgReceivedStatus(toUpdate);
                            } catch (Exception e) {
                                // 批量本身失败 → 整事件重投（与单条 MsgPersistFailedException 语义一致）
                                throw new com.xzll.business.exception.MsgPersistFailedException(
                                        "批量ACK更新失败: " + e.getMessage());
                            } finally {
                                com.xzll.business.metrics.C2CConsumeMetrics.segEnd("ackBulk", __ackBulk);
                            }
                        }
                    }
                    // 未落库（顺序反转）→ 修复或丢弃。
                    // v22b：insert 积压深时（pending 高位）5s 修复必然再次 miss——逐条调度只会制造
                    // 任务风暴 + 满队列 warn 洪峰（v21 实测 1.8K warn/s、20 万常驻任务、Mongo 往返翻倍）。
                    // pending 低位（浅积压/瞬时反转）保留逐条修复；高位整批放弃并聚合计数。
                    java.util.Set<String> notInsertedIds = new java.util.HashSet<>();
                    if (!notInserted.isEmpty()) {
                        if (ACK_REPAIR_PENDING.get() > ACK_REPAIR_PENDING_CAP / 4) {
                            ACK_REPAIR_DROP_COUNT.add(notInserted.size());
                            long now = System.currentTimeMillis();
                            if (now - ACK_REPAIR_DROP_LAST_LOG_MS >= 1000) {
                                ACK_REPAIR_DROP_LAST_LOG_MS = now;
                                log.warn("批量ACK修复放弃(insert积压深,5s修复必再miss): 累计丢弃={}条, pending={}",
                                        ACK_REPAIR_DROP_COUNT.sum(), ACK_REPAIR_PENDING.get());
                            }
                        } else {
                            for (C2CReceivedMsgAckAO ack : notInserted) {
                                notInsertedIds.add(ack.getMsgId());
                                if (ack.getRepairCount() != null && ack.getRepairCount() > 0) {
                                    logOrphanDrop("批量", ack.getMsgId(), ack.getChatId());
                                } else {
                                    ack.setRepairCount(1);
                                    ACK_REPAIR_SCHED_COUNT.add(1);
                                    scheduleLocalAckRepair(ack);
                                }
                            }
                        }
                        log.info("批量ACK顺序反转修复(本机延迟{}s): n={}/{}, 累计调度={} 累计放弃={}",
                                ACK_REPAIR_DELAY_SECONDS, notInserted.size(), ackBatch.size(),
                                ACK_REPAIR_SCHED_COUNT.sum(), ACK_REPAIR_DROP_COUNT.sum());
                    }
                    // 已更新（或终态守卫拦截）的推送回执给发送方；未落库的不推（与旧路径 exception 语义一致）
                    for (C2CReceivedMsgAckAO ack : toUpdate) {
                        if (notInsertedIds.contains(ack.getMsgId())) {
                            continue;
                        }
                        try {
                            c2CClientReceivedAckMsgHandler.pushClientAckToSender(ack);
                        } catch (Exception e) {
                            log.debug("批量ACK推送异常(不影响主流程): msgId={}, err={}", ack.getMsgId(), e.getMessage());
                        }
                    }
                }
                return;
            case ImConstant.ClusterEventTypeConstant.C2C_CLIENT_WITHDRAW_MSG:
                C2CWithdrawMsgAO c2CWithdrawMsgAo = JSONUtil.toBean(clusterEvent.getData(), C2CWithdrawMsgAO.class);
                c2CClientWithdrawMsgHandler.clientWithdrawMsgDeal(c2CWithdrawMsgAo);
                return;
            case ImConstant.ClusterEventTypeConstant.C2C_READ_RECEIPT:
                ReadReceiptAO readReceiptAO = JSONUtil.toBean(clusterEvent.getData(), ReadReceiptAO.class);
                c2CMsgReadStatusHandler.handleReadStatus(
                    readReceiptAO.getLastReadMsgId(),
                    readReceiptAO.getFromUserId(),
                    readReceiptAO.getToUserId(),
                    readReceiptAO.getChatId()
                );
                return;
            default:
                log.warn("不适配的事件类型:{},请检查", clusterEvent);
        }
    }
}
