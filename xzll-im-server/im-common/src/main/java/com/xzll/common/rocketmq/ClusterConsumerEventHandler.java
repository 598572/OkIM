package com.xzll.common.rocketmq;

import cn.hutool.json.JSONUtil;
import org.apache.rocketmq.client.consumer.listener.ConsumeConcurrentlyStatus;
import org.apache.rocketmq.client.consumer.listener.ConsumeOrderlyStatus;
import org.apache.rocketmq.common.message.MessageExt;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

/**
 * @Author: hzz
 * @Date: 2023/3/1 09:27:15
 * @Description: 消费模板类 在 RocketMQMsgListener类中调用
 */
public class ClusterConsumerEventHandler {
	private static final Logger logger = LoggerFactory.getLogger(ClusterConsumerEventHandler.class);


	private RocketMQClusterEventListener listener;


	public ClusterConsumerEventHandler(RocketMQClusterEventListener listener) {
		this.listener = listener;
	}

	/**
	 * 消费消息模板方法（定义一些消费时候公共逻辑）
	 *
	 * @param message
	 * @return
	 */
	public ConsumeConcurrentlyStatus messageHandle(MessageExt message) {
		String body = null;
		ClusterEvent clusterEvent;
		try {
			body = new String(message.getBody());
			clusterEvent = JSONUtil.toBean(body, ClusterEvent.class);
		} catch (Exception e) {
			logger.error("解码事件对象异常, topic={}, tags={}, queueId={}, body={}", message.getTopic(), message.getTags(), message.getQueueId(), body);
			return ConsumeConcurrentlyStatus.CONSUME_SUCCESS;
		}

		if (null == clusterEvent) {
			logger.error("事件对象null, topic={}, tags={}, queueId={}, body={}", message.getTopic(), message.getTags(), message.getQueueId(), body);
			return ConsumeConcurrentlyStatus.CONSUME_SUCCESS;
		}
		if (logger.isDebugEnabled()) {
			// ch08批A(P01)：完整 body 仅在 DEBUG 输出，热路径 INFO 不再逐条序列化整个消息体
			logger.debug("事件处理开始执行, topic={}, tags={}, queueId={}, bornTimestamp={}, storeTimestamp={}, body={}",
					message.getTopic(), message.getTags(), message.getQueueId(), message.getBornTimestamp(), message.getStoreTimestamp(), body);
		}
		try {
			listener.handleEvent(message.getTopic(), clusterEvent);
		} catch (Exception e) {
			logger.error("事件处理失败, topic={}, tags={}, queueId={}, body={}", message.getTopic(), message.getTags(), message.getQueueId(), body, e);
			//当返回此状态时 rocketMQ将进行重试
			return ConsumeConcurrentlyStatus.RECONSUME_LATER;
		}

		return ConsumeConcurrentlyStatus.CONSUME_SUCCESS;
	}

	/**
	 * ch08 v21：批量消费模板——整批解码后交付 supportsBatchConsumption 的监听器；
	 * 解码失败的坏行丢弃（与逐条版"解码失败 CONSUME_SUCCESS"语义一致）；
	 * 业务异常整批 RECONSUME_LATER（重投后逐条幂等兜底）。
	 */
	public boolean supportsBatchConsumption() {
		return listener.supportsBatchConsumption();
	}

	public ConsumeConcurrentlyStatus messageHandleBatch(java.util.List<MessageExt> messages) {
		if (messages == null || messages.isEmpty()) {
			return ConsumeConcurrentlyStatus.CONSUME_SUCCESS;
		}
		String topic = messages.get(0).getTopic();
		java.util.List<ClusterEvent> valid = new java.util.ArrayList<>(messages.size());
		for (MessageExt message : messages) {
			try {
				ClusterEvent clusterEvent = JSONUtil.toBean(new String(message.getBody()), ClusterEvent.class);
				if (null == clusterEvent) {
					logger.error("批量事件对象null, topic={}, queueId={}", message.getTopic(), message.getQueueId());
					continue;
				}
				valid.add(clusterEvent);
			} catch (Exception e) {
				logger.error("批量解码事件对象异常, topic={}, queueId={}", message.getTopic(), message.getQueueId(), e);
			}
		}
		if (valid.isEmpty()) {
			return ConsumeConcurrentlyStatus.CONSUME_SUCCESS;
		}
		try {
			listener.handleEventBatch(topic, valid);
		} catch (Exception e) {
			logger.error("批量事件处理失败, topic={}, count={}", topic, valid.size(), e);
			return ConsumeConcurrentlyStatus.RECONSUME_LATER;
		}
		return ConsumeConcurrentlyStatus.CONSUME_SUCCESS;
	}

	public ConsumeOrderlyStatus orderMessageHandle(MessageExt message) {
		String body = null;
		ClusterEvent clusterEvent;
		try {
			body = new String(message.getBody());
			clusterEvent = JSONUtil.toBean(body, ClusterEvent.class);
		} catch (Exception e) {
			logger.error("解码事件对象异常, topic={}, tags={}, queueId={}, body={}", message.getTopic(), message.getTags(), message.getQueueId(), body);
			return ConsumeOrderlyStatus.SUCCESS;
		}

		if (null == clusterEvent) {
			logger.error("事件对象null, topic={}, tags={}, queueId={}, body={}", message.getTopic(), message.getTags(), message.getQueueId(), body);
			return ConsumeOrderlyStatus.SUCCESS;
		}
		if (logger.isDebugEnabled()) {
			// ch08批A(P01)：同上，顺序消费模板保持一致
			logger.debug("事件处理开始执行, topic={}, tags={}, queueId={}, bornTimestamp={}, storeTimestamp={}, body={}",
					message.getTopic(), message.getTags(), message.getQueueId(), message.getBornTimestamp(), message.getStoreTimestamp(), body);
		}
		try {
			listener.handleEvent(message.getTopic(), clusterEvent);
		} catch (Exception e) {
			logger.error("事件处理失败, topic={}, tags={}, queueId={}, body={}", message.getTopic(), message.getTags(), message.getQueueId(), body, e);
			//当返回此状态时 rocketMQ将进行重试
			return ConsumeOrderlyStatus.SUSPEND_CURRENT_QUEUE_A_MOMENT;
		}
		return ConsumeOrderlyStatus.SUCCESS;
	}
}
