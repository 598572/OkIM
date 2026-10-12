package com.xzll.connect.cluster.provider;


import cn.hutool.json.JSONUtil;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.common.pojo.request.C2CReceivedMsgAckAO;
import com.xzll.common.pojo.request.C2COffLineMsgAO;
import com.xzll.common.pojo.request.C2CWithdrawMsgAO;
import com.xzll.common.pojo.request.ReadReceiptAO;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.connect.cluster.mq.RocketMqProducerWrap;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

import jakarta.annotation.Resource;

/**
 * @Author: hzz
 * @Date: 2021/9/3 12:47:09
 * @Description: rocketMq 生产者包装类
 */
@Slf4j
@Component
public class C2CMsgProvider {

    private static final String C2C_TOPIC = ImConstant.TopicConstant.XZLL_C2CMSG_TOPIC;

    @Resource
    private RocketMqProducerWrap rocketMqProducerWrap;

    /**
     * ch08 §12.17：构造单聊发送事件（同步路径与入口微批量共用同一封装格式）
     */
    public static ClusterEvent buildC2CSendEvent(C2CSendMsgAO dto) {
        ClusterEvent clusterEvent = new ClusterEvent();
        // ch08压力：手写 JSON 替代 hutool 反射序列化（直发回退路径残留热点）
        clusterEvent.setData(com.xzll.connect.util.FastJson.c2cSendMsgAo(dto));
        clusterEvent.setClusterEventType(ImConstant.ClusterEventTypeConstant.C2C_SEND_MSG);
        return clusterEvent;
    }


    /**
     * 发送消息，根据指定topic和事件数据
     *
     * @param dto
     * @return
     */
    /**
     * ch08 万级 QPS：异步版单聊入口发送（回调语义见 wrap.sendClusterEventAsync）。
     * onEnqueued=broker SEND_OK（可发成功 ACK/推进投递）；onFailed=失败或结果不确定（不发成功 ACK）。
     */
    public boolean sendC2CMsgAsync(C2CSendMsgAO dto, Runnable onEnqueued, java.util.function.Consumer<String> onFailed) {
        ClusterEvent clusterEvent = new ClusterEvent();
        clusterEvent.setData(JSONUtil.toJsonStr(dto));
        clusterEvent.setClusterEventType(ImConstant.ClusterEventTypeConstant.C2C_SEND_MSG);
        return rocketMqProducerWrap.sendClusterEventAsync(C2CMsgProvider.C2C_TOPIC, clusterEvent, dto.getMsgId(),
            onEnqueued, onFailed);
    }

    public boolean sendC2CMsg(C2CSendMsgAO dto) {
        boolean result = false;
        try {
            result = rocketMqProducerWrap.sendClusterEvent(C2CMsgProvider.C2C_TOPIC,
                    buildC2CSendEvent(dto), dto.getMsgId());
            log.debug("往mq发送单聊消息结果:{}", result);
        } catch (Exception e) {
            log.error("往mq发送单聊消息失败:", e);
        }
        return result;
    }

    /**
     * 往mq 发送离线消息 （用于更新消息状态）
     *
     * @param dto
     * @return
     */
    public boolean offLineMsg(C2COffLineMsgAO dto) {
        boolean result = false;
        try {
            ClusterEvent clusterEvent = new ClusterEvent();
            clusterEvent.setData(JSONUtil.toJsonStr(dto));
            clusterEvent.setClusterEventType(ImConstant.ClusterEventTypeConstant.C2C_OFF_LINE_MSG);
            result = rocketMqProducerWrap.sendClusterEvent(C2CMsgProvider.C2C_TOPIC, clusterEvent, dto.getMsgId());
            log.debug("往mq发送离线消息结果:{}", result);
        } catch (Exception e) {
            log.error("往mq发送离线消息失败:", e);
        }
        return result;
    }

    /**
     * 往mq 发送接收方ack消息，用于更新消息状态以及响应给消息发送方ack
     *
     * @param dto
     * @return
     */
    public boolean clientResponseAck(C2CReceivedMsgAckAO dto) {
        boolean result = false;
        try {
            ClusterEvent clusterEvent = new ClusterEvent();
            clusterEvent.setData(JSONUtil.toJsonStr(dto));
            clusterEvent.setClusterEventType(ImConstant.ClusterEventTypeConstant.C2C_CLIENT_RECEIVED_ACK_MSG);
            result = rocketMqProducerWrap.sendClusterEvent(C2CMsgProvider.C2C_TOPIC, clusterEvent, dto.getMsgId());
            log.debug("往mq发送客户端ack消息结果:{}", result);
        } catch (Exception e) {
            log.error("往mq发送客户端ack消息失败:", e);
        }
        return result;
    }

    /**
     * ch08万级QPS：发送客户端 ACK 批量事件（多条 ack 一次入队，business 循环处理）。
     * 返回 false 表示发送失败（调用方降级逐条）。
     */
    public boolean sendClientAckBatch(ClusterEvent batchEvent) {
        try {
            return rocketMqProducerWrap.sendClusterEvent(C2CMsgProvider.C2C_TOPIC, batchEvent,
                String.valueOf(System.currentTimeMillis()));
        } catch (Exception e) {
            log.error("往mq发送客户端ack批量事件失败:", e);
            return false;
        }
    }

    /**
     * ch08修复：异步版 ACK 批量事件——flusher 是单线程，同步发送（超时最长 10s）一旦遭遇
     * broker 抖动，排空速率即跌破入队速率，20k 缓冲被打满，dack 被批量拒收。
     * onFailed=失败或结果不确定（回调线程重缓冲，at-least-once；business 侧按 msgId 幂等）。
     */
    public boolean sendClientAckBatchAsync(ClusterEvent batchEvent, java.util.function.Consumer<String> onFailed) {
        return rocketMqProducerWrap.sendClusterEventAsync(C2CMsgProvider.C2C_TOPIC, batchEvent,
            String.valueOf(System.currentTimeMillis()), () -> { }, onFailed);
    }

    /**
     * 往mq 发送撤回消息，用于更新消息状态为撤回以及发撤回消息
     *
     * @param ao
     * @return
     */
    public boolean sendWithdrawMsg(C2CWithdrawMsgAO ao) {
        boolean result = false;
        try {
            ClusterEvent clusterEvent = new ClusterEvent();
            clusterEvent.setData(JSONUtil.toJsonStr(ao));
            clusterEvent.setClusterEventType(ImConstant.ClusterEventTypeConstant.C2C_CLIENT_WITHDRAW_MSG);
            result = rocketMqProducerWrap.sendClusterEvent(C2CMsgProvider.C2C_TOPIC, clusterEvent, ao.getMsgId());
            log.debug("往mq发送客户端撤回消息结果:{}", result);
        } catch (Exception e) {
            log.error("往mq发送客户端撤回消息失败:", e);
        }
        return result;
    }

    /**
     * 往mq发送已读回执事件（水位线机制），im-business消费后批量更新MySQL+MongoDB消息状态
     */
    public boolean sendReadReceiptEvent(ReadReceiptAO dto) {
        boolean result = false;
        try {
            ClusterEvent clusterEvent = new ClusterEvent();
            clusterEvent.setData(JSONUtil.toJsonStr(dto));
            clusterEvent.setClusterEventType(ImConstant.ClusterEventTypeConstant.C2C_READ_RECEIPT);
            result = rocketMqProducerWrap.sendClusterEvent(C2CMsgProvider.C2C_TOPIC, clusterEvent, dto.getChatId());
            log.debug("往mq发送已读回执事件结果:{}", result);
        } catch (Exception e) {
            log.error("往mq发送已读回执事件失败:", e);
        }
        return result;
    }
}
