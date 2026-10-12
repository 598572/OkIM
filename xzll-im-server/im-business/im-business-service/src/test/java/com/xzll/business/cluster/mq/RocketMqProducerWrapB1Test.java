package com.xzll.business.cluster.mq;

import com.xzll.common.rocketmq.ClusterEvent;
import org.apache.rocketmq.client.producer.DefaultMQProducer;
import org.apache.rocketmq.client.producer.SendResult;
import org.apache.rocketmq.client.producer.SendStatus;
import org.apache.rocketmq.common.message.Message;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.mockito.junit.jupiter.MockitoSettings;
import org.mockito.quality.Strictness;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.when;

/**
 * ch08批B1(R05)：MQ 发送不得假成功——非 SEND_OK 一律返回 false。
 */
@ExtendWith(MockitoExtension.class)
@MockitoSettings(strictness = Strictness.LENIENT)
class RocketMqProducerWrapB1Test {

    @Mock
    private DefaultMQProducer defaultMQProducer;

    @InjectMocks
    private RocketMqProducerWrap wrap;

    private ClusterEvent event;

    @BeforeEach
    void setUp() {
        event = new ClusterEvent();
        event.setClusterEventType(1);
        event.setData("{}");
        event.setBalanceId("b-1");
    }

    private SendResult result(SendStatus status) {
        SendResult r = new SendResult();
        r.setSendStatus(status);
        return r;
    }

    @Test
    void sendClusterEvent_sendOk_true() throws Exception {
        when(defaultMQProducer.send(any(Message.class), any(), anyString())).thenReturn(result(SendStatus.SEND_OK));
        assertTrue(wrap.sendClusterEvent("topic-x", event, "b-1"));
    }

    @Test
    void sendClusterEvent_flushDiskTimeout_false_notFakeSuccess() throws Exception {
        when(defaultMQProducer.send(any(Message.class), any(), anyString()))
            .thenReturn(result(SendStatus.FLUSH_DISK_TIMEOUT));
        assertFalse(wrap.sendClusterEvent("topic-x", event, "b-1"), "非 SEND_OK 必须返回 false");
    }

    @Test
    void sendClusterEvent_sendThrows_false() throws Exception {
        when(defaultMQProducer.send(any(Message.class), any(), anyString())).thenThrow(new RuntimeException("broker down"));
        assertFalse(wrap.sendClusterEvent("topic-x", event, "b-1"));
    }

    @Test
    void sendDelayClusterEvent_nonOk_false() throws Exception {
        when(defaultMQProducer.send(any(Message.class), any(), anyString()))
            .thenReturn(result(SendStatus.SLAVE_NOT_AVAILABLE));
        assertFalse(wrap.sendDelayClusterEvent("topic-x", event, "b-1", 5));
    }

    @Test
    void sendDelayClusterEvent_sendOk_true() throws Exception {
        when(defaultMQProducer.send(any(Message.class), any(), anyString())).thenReturn(result(SendStatus.SEND_OK));
        assertTrue(wrap.sendDelayClusterEvent("topic-x", event, "b-1", 5));
    }
}
