package com.xzll.connect.cluster.mq;


import cn.hutool.json.JSONUtil;
import com.xzll.common.rocketmq.ClusterEvent;
import lombok.extern.slf4j.Slf4j;
import org.apache.commons.lang3.StringUtils;
import org.apache.rocketmq.client.producer.DefaultMQProducer;
import org.apache.rocketmq.client.producer.MessageQueueSelector;
import org.apache.rocketmq.client.producer.SendResult;
import org.apache.rocketmq.client.producer.SendCallback;
import org.apache.rocketmq.client.producer.SendStatus;
import org.apache.rocketmq.common.message.Message;
import org.apache.rocketmq.common.message.MessageQueue;
import org.springframework.stereotype.Component;

import jakarta.annotation.Resource;
import java.util.List;

/**
 * @Author: hzz
 * @Date: 2021/9/3 12:47:09
 * @Description: rocketMq 生产者包装类
 */
@Slf4j
@Component
public class RocketMqProducerWrap {


    // v20：producer 实例池（RocketMqConfig 装配 4 实例，独立 TCP 通道/事件循环），
    // 轮询发送摊薄单通道同步发送 RT 尾巴；同步/异步路径共用。
    @Resource
    private java.util.List<DefaultMQProducer> producerPool;
    private final java.util.concurrent.atomic.AtomicInteger producerRoundRobin =
            new java.util.concurrent.atomic.AtomicInteger();

    private DefaultMQProducer nextProducer() {
        return producerPool.get(Math.floorMod(producerRoundRobin.getAndIncrement(), producerPool.size()));
    }

    // ch08 批E（万级QPS元凶修复）：自有在途闸。RocketMQ producer 内建异步窗口
    // （semaphoreAsyncSendNums，默认 65535）耗尽时，提交线程会在 tryAcquire 上阻塞，
    // 把 ws-biz 派发拖成"许可释放速率"（10K 压测实测：每节点派发坍缩到 ~1650/s、
    // ACK 延迟膨胀到 30s+）。这里用零等待计数闸快速失败：满 → return false
    // （调用方按"未可靠入队"处理，不发成功 ACK，SDK 超时重发兜底）。
    // v11（深度实验）：裸客户端 1 条在途=15K/s、8192 条在途=1250/s/节点——回调排空速率
    // 随在途深度塌缩（responseTable/超时扫描随深度衰减，版本无关）。闸降到 1024 换低深度
    // 高排空；系统属性可覆写（-Dim.mq.maxInflightAsyncSends=...），线上调参不重编译。
    private static final int MAX_INFLIGHT_ASYNC_SENDS =
            Integer.getInteger("im.mq.maxInflightAsyncSends", 1024);
    private final java.util.concurrent.atomic.AtomicInteger inflightAsyncSends =
            new java.util.concurrent.atomic.AtomicInteger();
    private final java.util.concurrent.atomic.AtomicLong gateRejectSeq = new java.util.concurrent.atomic.AtomicLong();

    /**
     * 发送消息，根据指定topic和事件数据
     *
     * ch08批B1(R05)：balanceId 非空时以 balanceId 为 selector 参数真实发送（修复原 todo 死分支
     * "不发送仍 return true"的静默丢消息）；所有路径校验 SEND_OK，非 OK 返回 false。
     *
     * @param topic
     * @param event
     * @return
     */
    public boolean sendClusterEvent(String topic, ClusterEvent event) {
        if (null == event || StringUtils.isBlank(topic)) {
            return false;
        }
        try {
            String json = JSONUtil.toJsonStr(event);
            //序列化为字节流
            byte[] body = json.getBytes();
            Message message = new Message(topic, body);
            SendResult sendResult;
            if (StringUtils.isBlank(event.getBalanceId())) {
                sendResult = nextProducer().send(message);
            } else {
                sendResult = nextProducer().send(message, new MessageQueueSelector() {
                    @Override
                    public MessageQueue select(List<MessageQueue> mqs, Message msg, Object arg) {
                        String balanceId = (String) arg;
                        int index = balanceId.hashCode() % mqs.size();
                        return mqs.get(Math.abs(index));
                    }
                }, event.getBalanceId());
            }
            if (!isSendOk(sendResult)) {
                log.error("发送mq消息非SEND_OK，topic: {}, sendStatus: {}",
                    topic, sendResult == null ? "null" : sendResult.getSendStatus());
                return false;
            }
            log.debug("发送mq消息_topic:{}发送结果:{}", topic, JSONUtil.toJsonStr(sendResult));
            return true;
        } catch (Exception e) {
            log.error("发送mq发生异常", e);
            return false;
        }
    }

    /**
     * 发送顺序消息，根据指定topic和消息id(相同消息id 将会进入同一个队列中)
     *
     * ch08批B1(R05)：校验 SEND_OK，非 OK 返回 false（调用方据此走失败分支，不发成功 ACK）。
     *
     * @param topic
     * @param event
     * @param msgId 用于保证顺序的业务ID (这里是消息id) 根据消息id 实现局部有序，尽最大努力在有序的同时保证性能
     * @return
     */
    public boolean sendClusterEvent(String topic, ClusterEvent event, String msgId) {
        if (null == event || StringUtils.isBlank(topic)) {
            return false;
        }
        try {
            String json = JSONUtil.toJsonStr(event);
            // 序列化为字节流
            byte[] body = json.getBytes();
            Message message = new Message(topic, body);

            // 发送顺序消息
            // v18b：同步发送 RT 直方图（entry 主路径此前无仪表，ack p99 尾巴归因全靠猜）
            long sendStartNanos = System.nanoTime();
            SendResult sendResult = nextProducer().send(message, new MessageQueueSelector() {
                @Override
                public MessageQueue select(List<MessageQueue> mqs, Message msg, Object arg) {
                    String msgId = (String) arg;
                    int index = msgId.hashCode() % mqs.size();
                    return mqs.get(Math.abs(index));
                }
            }, msgId);
            com.xzll.connect.metrics.ConnectMetrics.MQ_SEND_ROUNDTRIP
                    .labels("sync").observe((System.nanoTime() - sendStartNanos) / 1_000_000.0);
            if (!isSendOk(sendResult)) {
                log.error("发送顺序mq消息非SEND_OK，topic: {}, msgId: {}, sendStatus: {}",
                    topic, msgId, sendResult == null ? "null" : sendResult.getSendStatus());
                return false;
            }
            log.debug("发送顺序mq消息_topic:{}发送结果:{}", topic, JSONUtil.toJsonStr(sendResult));
            return true;
        } catch (Exception e) {
            log.error("发送顺序mq发生异常e:", e);
            return false;
        }
    }

    /**
     * ch08 万级 QPS：带回调的异步发送（入口线程不再阻塞等待 broker ack）。
     * onSuccess 且 SEND_OK → onEnqueued（消息已可靠入队，可发成功 ACK/推进投递）；
     * onException 或非 SEND_OK → onFailed（结果不确定，调用方不得发成功 ACK）。
     * 同步提交异常 → 返回 false（不触发回调，由调用方处理）。
     */
    public boolean sendClusterEventAsync(String topic, ClusterEvent event, String balanceId,
                                         Runnable onEnqueued, java.util.function.Consumer<String> onFailed) {
        if (null == event || StringUtils.isBlank(topic)) {
            return false;
        }
        // 零等待占位（绝不阻塞调用线程）；终态回调恰一次释放
        if (inflightAsyncSends.incrementAndGet() > MAX_INFLIGHT_ASYNC_SENDS) {
            inflightAsyncSends.decrementAndGet();
            com.xzll.connect.metrics.ConnectMetrics.MQ_SEND_REJECTED.inc();
            com.xzll.connect.metrics.ConnectMetrics.MQ_SEND_INFLIGHT.set(inflightAsyncSends.get());
            long n = gateRejectSeq.incrementAndGet();
            if (n % 100 == 1) {
                log.warn("MQ异步在途闸已满({})，快速拒绝提交（不发ACK，SDK重发兜底，累计{}次，采样1/100） - topic: {}",
                        MAX_INFLIGHT_ASYNC_SENDS, n, topic);
            }
            return false;
        }
        com.xzll.connect.metrics.ConnectMetrics.MQ_SEND_INFLIGHT.set(inflightAsyncSends.get());
        final long submitNanos = System.nanoTime();
        try {
            byte[] body = JSONUtil.toJsonStr(event).getBytes();
            Message message = new Message(topic, body);
            nextProducer().send(message, new MessageQueueSelector() {
                @Override
                public MessageQueue select(List<MessageQueue> mqs, Message msg, Object arg) {
                    String bid = (String) arg;
                    int index = bid.hashCode() % mqs.size();
                    return mqs.get(Math.abs(index));
                }
            }, balanceId, new SendCallback() {
                private void release() {
                    inflightAsyncSends.decrementAndGet();
                }

                @Override
                public void onSuccess(SendResult sendResult) {
                    release();
                    com.xzll.connect.metrics.ConnectMetrics.MQ_SEND_ROUNDTRIP
                            .labels("ok").observe((System.nanoTime() - submitNanos) / 1_000_000.0);
                    if (isSendOk(sendResult)) {
                        onEnqueued.run();
                    } else {
                        onFailed.accept("非SEND_OK: " + (sendResult == null ? "null" : sendResult.getSendStatus()));
                    }
                }

                @Override
                public void onException(Throwable e) {
                    release();
                    com.xzll.connect.metrics.ConnectMetrics.MQ_SEND_ROUNDTRIP
                            .labels("failed").observe((System.nanoTime() - submitNanos) / 1_000_000.0);
                    onFailed.accept("onException: " + e.getMessage());
                }
            });
            return true;
        } catch (Exception e) {
            inflightAsyncSends.decrementAndGet();
            com.xzll.connect.metrics.ConnectMetrics.MQ_SEND_INFLIGHT.set(inflightAsyncSends.get());
            com.xzll.connect.metrics.ConnectMetrics.MQ_SEND_ROUNDTRIP
                    .labels("failed").observe((System.nanoTime() - submitNanos) / 1_000_000.0);
            log.error("异步发送mq消息同步异常，topic: {}, balanceId: {}", topic, balanceId, e);
            return false;
        }
    }

    /**
     * ch08批B1(R05)：SendResult 有效性判定（null 或非 SEND_OK 均视为失败）
     */
    private boolean isSendOk(SendResult sendResult) {
        return sendResult != null && SendStatus.SEND_OK == sendResult.getSendStatus();
    }

    /**
     * ch08 §12.17：入口微批量底层——同一队列的一组消息一次同步批量发送
     * （broker 原生 batch：单次 RPC 整批落盘确认）。SEND_OK 即整批确认；
     * 失败整批返回 false（调用方逐条降级兜底，语义与逐条同步路径一致）。
     *
     * 注意：显式指定 MessageQueue 的发送不会触发该实例的路由加载（首个坑：4 实例
     * 各自独立路由表，未预热的实例直接抛 "The broker not exist"）——发送前必须
     * 用【同一个实例】fetchPublishMessageQueues 预热（热身后为本地路由表查读）。
     */
    public boolean sendBatchToQueue(String topic, java.util.List<Message> msgs, MessageQueue mq) {
        if (msgs == null || msgs.isEmpty() || mq == null || StringUtils.isBlank(topic)) {
            return false;
        }
        try {
            DefaultMQProducer producer = nextProducer();
            producer.getDefaultMQProducerImpl().fetchPublishMessageQueues(topic);
            long sendStartNanos = System.nanoTime();
            SendResult sendResult = producer.send(msgs, mq);
            com.xzll.connect.metrics.ConnectMetrics.MQ_SEND_ROUNDTRIP
                    .labels("batch").observe((System.nanoTime() - sendStartNanos) / 1_000_000.0);
            if (!isSendOk(sendResult)) {
                log.error("批量发送mq消息非SEND_OK，topic: {}, size: {}, sendStatus: {}",
                        topic, msgs.size(), sendResult == null ? "null" : sendResult.getSendStatus());
                return false;
            }
            return true;
        } catch (Exception e) {
            log.error("批量发送mq消息异常，topic: {}, size: {}, queue: {}", topic, msgs.size(), mq, e);
            return false;
        }
    }

    /**
     * ch08 §12.21：异步批量发送——flush 线程提交后立即返回，broker 偶发 send 尖峰
     * 不再占死 flush 线程（同步版实测把入口聚合 wait 顶到 p95=905ms）。
     * 闸满/提交异常时同步降级（阻塞但保消息终态）。onOk=SEND_OK 整批确认；
     * onFail=失败或结果不确定（调用方逐条降级兜底）。
     */
    public void sendBatchToQueueAsync(String topic, java.util.List<Message> msgs, MessageQueue mq,
                                      Runnable onOk, java.util.function.Consumer<Throwable> onFail) {
        if (msgs == null || msgs.isEmpty() || mq == null || StringUtils.isBlank(topic)) {
            onFail.accept(new IllegalArgumentException("bad batch args"));
            return;
        }
        try {
            DefaultMQProducer producer = nextProducer();
            // ch08 §12.21（尾部终裁）：flush 路径【禁止】fetch 预热——路由表瞬时失效时该调用
            // 同步走 NS 远程查询（130/132 为空路由 NS）一次卡 700ms，guard 期间整组消息滞留
            // （实测 wait p95=684ms、buffer 锯齿 3711）。预热改由 batcher 启动时
            // warmupTopicRoutes 一次性完成 + 下面 not-exist 惰性自愈重试。
            if (inflightAsyncSends.addAndGet(msgs.size()) > MAX_INFLIGHT_ASYNC_SENDS) {
                inflightAsyncSends.addAndGet(-msgs.size());
                // 闸满：同步降级（不堵在异步在途上，保批消息立刻有终态）
                long t0 = System.nanoTime();
                boolean ok;
                try {
                    ok = isSendOk(producer.send(msgs, mq));
                } catch (Exception se) {
                    ok = false;
                }
                com.xzll.connect.metrics.ConnectMetrics.MQ_SEND_ROUNDTRIP
                        .labels("batch").observe((System.nanoTime() - t0) / 1_000_000.0);
                if (ok) onOk.run(); else onFail.accept(new Exception("gate-full-sync-fallback-failed"));
                return;
            }
            final int n = msgs.size();
            long submitNanos = System.nanoTime();
            try {
                producer.send(msgs, mq, new SendCallback() {
                private void release() {
                    inflightAsyncSends.addAndGet(-n);
                    com.xzll.connect.metrics.ConnectMetrics.MQ_SEND_INFLIGHT.set(inflightAsyncSends.get());
                }

                @Override
                public void onSuccess(SendResult sendResult) {
                    release();
                    com.xzll.connect.metrics.ConnectMetrics.MQ_SEND_ROUNDTRIP
                            .labels("batch").observe((System.nanoTime() - submitNanos) / 1_000_000.0);
                    if (isSendOk(sendResult)) {
                        onOk.run();
                    } else {
                        onFail.accept(new Exception("非SEND_OK: " + (sendResult == null ? "null" : sendResult.getSendStatus())));
                    }
                }

                @Override
                public void onException(Throwable e) {
                    release();
                    com.xzll.connect.metrics.ConnectMetrics.MQ_SEND_ROUNDTRIP
                            .labels("batch").observe((System.nanoTime() - submitNanos) / 1_000_000.0);
                    log.error("异步批量发送失败，整批 {} 条降级 - queue: {}", n, mq, e);
                    onFail.accept(e);
                }
            });
            } catch (Exception submitEx) {
                // 路由表瞬时失效（The broker not exist）：该实例惰性预热后重试一次异步提交；
                // 仍失败才降级 onFail（整批逐条兜底）
                String msg = String.valueOf(submitEx.getMessage());
                if (msg.contains("not exist")) {
                    try {
                        producer.getDefaultMQProducerImpl().fetchPublishMessageQueues(topic);
                        producer.send(msgs, mq, new SendCallback() {
                            @Override
                            public void onSuccess(SendResult sendResult) {
                                if (isSendOk(sendResult)) {
                                    onOk.run();
                                } else {
                                    onFail.accept(new Exception("非SEND_OK(retry): " + sendResult.getSendStatus()));
                                }
                            }

                            @Override
                            public void onException(Throwable e) {
                                onFail.accept(e);
                            }
                        });
                        return;
                    } catch (Exception retryEx) {
                        log.error("异步批量发送路由自愈重试仍失败，topic: {}, size: {}", topic, msgs.size(), retryEx);
                        onFail.accept(retryEx);
                        return;
                    }
                }
                throw submitEx;
            }
        } catch (Exception e) {
            log.error("异步批量发送提交异常，topic: {}, size: {}, queue: {}", topic, msgs.size(), mq, e);
            onFail.accept(e);
        }
    }

    /**
     * ch08 §12.21：启动时对全部 producer 实例预热 topic 路由（显式队列批量发送的前提；
     * 运行期由 MQClientInstance 30s 定时任务维持，flush 路径不再做任何路由 IO）。
     */
    public void warmupTopicRoutes(String topic) {
        for (DefaultMQProducer producer : producerPool) {
            try {
                producer.getDefaultMQProducerImpl().fetchPublishMessageQueues(topic);
            } catch (Exception e) {
                log.warn("路由预热失败（实例 {}，惰性自愈兜底）- topic: {}", producer.getInstanceName(), topic);
            }
        }
    }

    /**
     * ch08 §12.17：topic 写队列路由快照（供聚合器按 msgId 哈希分组；
     * 与 MessageQueueSelector 同源数据，队列选择算式一致：abs(hash) % size）。
     * 路由未就绪/异常返回空表（调用方回退直发）。
     */
    public java.util.List<MessageQueue> topicWriteQueues(String topic) {
        try {
            return nextProducer().getDefaultMQProducerImpl().fetchPublishMessageQueues(topic);
        } catch (Exception e) {
            return java.util.Collections.emptyList();
        }
    }

}
