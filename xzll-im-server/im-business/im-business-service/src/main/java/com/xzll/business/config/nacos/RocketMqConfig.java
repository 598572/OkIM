package com.xzll.business.config.nacos;

import com.xzll.common.rocketmq.RocketMqConsumerMessageHook;
import lombok.Getter;
import lombok.extern.slf4j.Slf4j;
import lombok.Setter;
import org.apache.rocketmq.client.consumer.DefaultMQPushConsumer;
import org.apache.rocketmq.client.producer.DefaultMQProducer;
import org.apache.rocketmq.common.consumer.ConsumeFromWhere;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.cloud.context.config.annotation.RefreshScope;
import org.springframework.context.annotation.Bean;
import org.springframework.stereotype.Component;



/**
 * @Author: hzz
 * @Date: 2024/6/1 11:01:20
 * @Description: rocketMq配置  目前单独配置 ，方便每一个服务的特殊化
 */
@Setter
@Getter
@Component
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
        // v22：每次从 broker 拉取的消息数量（RocketMQ 默认 32——比 consumeMessageBatchMaxSize
        // 先卡住交付批量，insertMany 一直小批量。0=不覆盖默认；压测环境设 500 让批量真正生效）
        private int pullBatchSize;
        // v22d：单队列在飞消息阈值（默认 1000）——它决定"同时在处理的批次数"=并发度：
        // 批量 500 时 1000/500=2 批在飞（并发腰斩，实测吞吐反而 4.3K/s < 小批量的 6.5K/s）；
        // 放大到 5000 → 10 批/队列 × 8 队列 = 80 并发，I/O 型任务吃满消费线程池。0=不覆盖
        private int pullThresholdForQueue;
        // v22d：并发消费的位点跨度上限（默认 2000）——大批量多批在飞时需同步放大，否则流控空转。0=不覆盖
        private int consumeConcurrentlyMaxSpan;
        // 消息消费超时时间（单位：分钟）
        private int consumeTimeout;
    }





    @Bean
    public DefaultMQProducer defaultMQProducer() {
        RocketMqConfig.ProducerConfig producerConfig = this.getProducer();
        DefaultMQProducer producer = new DefaultMQProducer(producerConfig.getProducerGroupName());
        producer.setNamesrvAddr(this.getServerAddr());
        producer.setMaxMessageSize(producerConfig.getMaxMessageSize());
        producer.setSendMsgTimeout(producerConfig.getSendMsgTimeout());
        producer.setRetryTimesWhenSendFailed(producerConfig.getRetryTimesWhenSendFailed());
        
        // 启动生产者
        try {
            producer.start();
        } catch (Exception e) {
            // ch08批B1(R05)：启动失败必须可见（不改变"不中断应用启动"的既有行为）
            log.error("RocketMQ producer 启动失败，MQ 发送将不可用 - group: {}, namesrv: {}",
                producerConfig.getProducerGroupName(), this.getServerAddr(), e);
        }
        return producer;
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
