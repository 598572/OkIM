package com.xzll.common.rocketmq;

import cn.hutool.core.collection.CollectionUtil;
import cn.hutool.json.JSONUtil;
import org.apache.rocketmq.client.consumer.listener.ConsumeConcurrentlyContext;
import org.apache.rocketmq.client.consumer.listener.ConsumeConcurrentlyStatus;
import org.apache.rocketmq.client.consumer.listener.MessageListenerConcurrently;
import org.apache.rocketmq.common.message.MessageExt;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import java.util.List;

/**
 * @Author: hzz
 *
 * @Date: 2023/2/28 18:13:17
 * @Description: 该类由创建consumer实例时候  通过new的方式注册到consumer上去 此为并发消费
 */
public class RocketMQConcurrentlyConsumerListener implements MessageListenerConcurrently {
	private static final Logger logger = LoggerFactory.getLogger(RocketMQConcurrentlyConsumerListener.class);


	private ClusterConsumerEventHandler clusterConsumerEventHandler;

	// ch08 v21：保留业务监听器引用（批量交付钩子 handleEventBatchEvents 直接回调它）
	private RocketMQClusterEventListener clusterEventListener;

	//该实例的对象创建是在   在consumer实例化后 注册该监听器的时候
	public RocketMQConcurrentlyConsumerListener(RocketMQClusterEventListener clusterEventListener) {
		this.clusterEventListener = clusterEventListener;
		this.clusterConsumerEventHandler = new ClusterConsumerEventHandler(clusterEventListener);
	}

	/**
	 * ch08 v21：是否启用批量交付（默认委托 handler 判定；子类可覆写强制开/关）。
	 */
	public boolean supportsBatchConsumption() {
		return clusterConsumerEventHandler.supportsBatchConsumption();
	}

	/**
	 * ch08 v21：整批交付入口（子类可覆写定制批量语义）。
	 */
	private java.util.List<ClusterEvent> decodeEvents(java.util.List<MessageExt> messages) {
		java.util.List<ClusterEvent> valid = new java.util.ArrayList<>(messages.size());
		for (MessageExt message : messages) {
			try {
				ClusterEvent e = JSONUtil.toBean(new String(message.getBody()), ClusterEvent.class);
				if (e != null) {
					valid.add(e);
				}
			} catch (Exception ex) {
				logger.error("批量解码事件对象异常, queueId={}", message.getQueueId(), ex);
			}
		}
		return valid;
	}

	public ConsumeConcurrentlyStatus handleEventBatch(List<MessageExt> messages) {
		return clusterConsumerEventHandler.messageHandleBatch(messages);
	}

	/**
	 * ch08 v21：ClusterEvent 级批量钩子（子类覆写点：解码后的整批业务事件）。
	 */
	public ConsumeConcurrentlyStatus handleEventBatchEvents(String topic, java.util.List<ClusterEvent> events) {
		try {
			clusterEventListener.handleEventBatch(topic, events);
			return ConsumeConcurrentlyStatus.CONSUME_SUCCESS;
		} catch (Exception e) {
			logger.error("批量事件业务处理失败, topic={}, count={}", topic, events.size(), e);
			// 与逐条版"处理失败 RECONSUME_LATER"语义一致；重投后逐条幂等兜底
			return ConsumeConcurrentlyStatus.RECONSUME_LATER;
		}
	}

	@Override
	public ConsumeConcurrentlyStatus consumeMessage(List<MessageExt> messages, ConsumeConcurrentlyContext context) {
		if (CollectionUtil.isEmpty(messages)) {
			return ConsumeConcurrentlyStatus.CONSUME_SUCCESS;
		}

		//2. 进行消息处理
		// ch08 v21：声明支持批量的监听器整批交付（自适应微批量：低流量小批/高流量大批）；
		// 其余消费者保持逐条语义不变。
		if (supportsBatchConsumption()) {
			return handleEventBatchEvents(messages.get(0).getTopic(),
					decodeEvents(messages));
		}
		for (MessageExt message : messages) {
			long startTime = System.currentTimeMillis();
			try {
				ConsumeConcurrentlyStatus status = clusterConsumerEventHandler.messageHandle(message);
				if (!status.equals(ConsumeConcurrentlyStatus.CONSUME_SUCCESS)) {
					return status;
				}

			} finally {
				long usedTime = System.currentTimeMillis() - startTime;
				if (logger.isDebugEnabled()) {
					// ch08批A(P01)：逐条耗时日志降 DEBUG；正常水位由 business 侧 30s 采样聚合日志（C2CConsumeMetrics）承载
					logger.debug("rocketMQ_消息处理耗时, usedTime={}, topic={}, tags={}, queueId={}", usedTime, message.getTopic(), message.getTags(), message.getQueueId());
				}
			}
		}
		// 如果没有return success ，consumer会重新消费该消息，直到return success
		return ConsumeConcurrentlyStatus.CONSUME_SUCCESS;
	}

}
