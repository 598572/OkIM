package com.xzll.common.rocketmq;


/**
 * @Author: hzz
 * @Date: 2023/3/1 09:29:10
 * @Description: 所有需要监听消息的地方 实现该接口 并自行定义感兴趣的topic
 */
public interface RocketMQClusterEventListener {
    void handleEvent(final String topicName, final ClusterEvent event);

    /**
     * ch08 v21：批量消费入口——返回 true 的监听器以 List<ClusterEvent> 整批交付
     * （consumeMessageBatchMaxSize 上限，天然自适应：低流量小批/高流量大批）。
     * 默认 false=逐条交付，其余消费者行为不变。
     */
    default boolean supportsBatchConsumption() {
        return false;
    }

    /**
     * ch08 v21：批量事件处理。默认实现逐条复用 handleEvent（全部既有消费者语义不变）；
     * 覆写方需保证逐条幂等（整批 RECONSUME 时重放安全）。
     */
    default void handleEventBatch(final String topicName, final java.util.List<ClusterEvent> events) {
        for (ClusterEvent event : events) {
            handleEvent(topicName, event);
        }
    }
}
