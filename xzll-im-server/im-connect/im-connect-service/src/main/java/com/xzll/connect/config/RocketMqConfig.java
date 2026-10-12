package com.xzll.connect.config;

import com.xzll.common.rocketmq.RocketMqConsumerMessageHook;
import com.xzll.common.rocketmq.RocketMqSendMessageHook;
import lombok.Getter;
import lombok.extern.slf4j.Slf4j;
import lombok.Setter;
import org.apache.rocketmq.client.consumer.DefaultMQPushConsumer;
import org.apache.rocketmq.client.exception.MQClientException;
import org.apache.rocketmq.client.producer.DefaultMQProducer;
import org.apache.rocketmq.common.consumer.ConsumeFromWhere;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.cloud.context.config.annotation.RefreshScope;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.stereotype.Component;


/**
 * @Author: hzz
 * @Date: 2024/6/1 11:01:20
 * @Description: rocketMq配置
 */
@Setter
@Getter
@RefreshScope
@ConfigurationProperties(prefix = "im.rocket")
@Slf4j
public class RocketMqConfig {

    //RocketMQ服务地址
    private String serverAddr;

    // 生产者配置
    private ProducerConfig producer;

    // 消费者配置
    private ConsumerConfig consumer;


    @Setter
    @Getter
    public static class ProducerConfig {
        // 生产者组名称
        private String producerGroupName;
        // 最大消息大小（单位：字节）
        private int maxMessageSize;
        // 发送消息的超时时间（单位：毫秒）
        private int sendMsgTimeout;
        // 消息发送失败的重试次数
        private int retryTimesWhenSendFailed;
        // ch08 §12.17：入口微批量总开关（false=逐条同步发送，行为与旧版完全一致）
        private boolean ingressBatchEnabled = false;
        // 聚合窗口毫秒数：窗口内同队列消息攒一批（低流量小批/高流量大批，自适应）
        private int ingressBatchWindowMs = 10;
        // 单批条数上限
        private int ingressBatchMaxSize = 200;
        // 聚合缓冲总容量：满则该条消息回退直发（背压逃生口）
        private int ingressBatchBufferCap = 4096;
        // 单批字节数上限：批量发送按总字节计 maxMessageSize，防整批被拒（ch08 §12.17 实测坑）
        private int ingressBatchMaxBytes = 131072;
    }

    @Setter
    @Getter
    public static class ConsumerConfig {
        // 消费者组名称
        private String consumerGroupName;
        // 消费线程池最小线程数
        private int consumeThreadMin;
        // 消费线程池最大线程数
        private int consumeThreadMax;
        // 最大重试消费次数
        private int maxReconsumeTimes;
        // 一次消费的消息数量
        private int consumeMessageBatchMaxSize;
        // 消息消费超时时间（单位：分钟）
        private int consumeTimeout;
    }



    @Bean
    public java.util.List<DefaultMQProducer> defaultMQProducerPool() {
        // v20：producer 实例池——单实例 = 单 TCP 通道 + 单响应处理管道，256 个 ws-biz 线程全部
        // 复用它时同步发送 RT P99 放大到 300-650ms（双发 5K 实测）。4 实例各自独立通道/事件
        // 循环，轮询发送。顺序消息按 msgId 哈希选队列、与发送实例无关，顺序性不变。
        // instanceName 必须互异：同名实例在 JVM 内共享 MQClientInstance（同通道），池化失效。
        int instances = 4;
        java.util.List<DefaultMQProducer> pool = new java.util.ArrayList<>();
        RocketMqConfig.ProducerConfig pc = this.getProducer();
        for (int i = 0; i < instances; i++) {
            DefaultMQProducer producer = new DefaultMQProducer(pc.getProducerGroupName());
            producer.setNamesrvAddr(this.getServerAddr());
            producer.setMaxMessageSize(pc.getMaxMessageSize());
            producer.setSendMsgTimeout(pc.getSendMsgTimeout());
            producer.setRetryTimesWhenSendFailed(pc.getRetryTimesWhenSendFailed());
            producer.setInstanceName("producer-" + i);
            producer.getDefaultMQProducerImpl().registerSendMessageHook(new RocketMqSendMessageHook());
            try {
                producer.start();
            } catch (MQClientException e) {
                log.error("RocketMQ producer[{}] 启动失败，MQ 发送将不可用 - group: {}, namesrv: {}",
                        i, pc.getProducerGroupName(), this.getServerAddr(), e);
            }
            pool.add(producer);
        }
        return pool;
    }

    @Bean
    public DefaultMQPushConsumer defaultMQPushConsumer() {
        RocketMqConfig.ConsumerConfig consumerConfig = this.getConsumer();
        DefaultMQPushConsumer consumer = new DefaultMQPushConsumer(consumerConfig.getConsumerGroupName());
        consumer.setNamesrvAddr(this.getServerAddr());
        consumer.setConsumeThreadMin(consumerConfig.getConsumeThreadMin());
        consumer.setConsumeThreadMax(consumerConfig.getConsumeThreadMax());
        consumer.setMaxReconsumeTimes(consumerConfig.getMaxReconsumeTimes());
        consumer.setConsumeMessageBatchMaxSize(consumerConfig.getConsumeMessageBatchMaxSize());
        consumer.setConsumeTimeout(consumerConfig.getConsumeTimeout());
        consumer.setConsumeFromWhere(ConsumeFromWhere.CONSUME_FROM_LAST_OFFSET);

        consumer.getDefaultMQPushConsumerImpl().registerConsumeMessageHook(new RocketMqConsumerMessageHook());
        return consumer;
    }
}
