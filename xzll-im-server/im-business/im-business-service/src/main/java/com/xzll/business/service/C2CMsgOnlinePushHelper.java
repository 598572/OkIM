package com.xzll.business.service;

import cn.hutool.json.JSONUtil;
import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.grpc.GrpcMessageService;
import com.xzll.common.pojo.request.C2COffLineMsgAO;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.common.util.ProtoConverterUtil;
import com.xzll.grpc.C2CMsgPush;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

/**
 * C2C 服务端主动消息的接收方推送（走查8轮根治「转发后接收方无任何通知」）。
 *
 * 背景：HTTP 入口的消息（逐条/合并转发）不走 im-connect 的 WebSocket 入口，
 * 而 C2CSendMsgHandler 只落库 + 回 ACK，不推接收方——接收方必须刷新才能看到。
 * 通路与 VideoCallServiceImpl.sendOneCallMsg 一致：gRPC 在线推 + 离线补投
 * C2C_OFF_LINE_MSG event（上线拉取 + MobPush 兜底）。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class C2CMsgOnlinePushHelper {

    private final GrpcMessageService grpcMessageService;
    private final RocketMqProducerWrap rocketMqProducerWrap;

    /**
     * 在线推接收方；离线（或推送异常）走 C2C_OFF_LINE_MSG event 补投。
     *
     * @return true=在线推送成功；false=已转入离线补投
     */
    public boolean pushOrOffline(String clientMsgId, String msgId, String fromId, String toId,
                                 String chatId, String content, Integer format, Long createTime) {
        C2CMsgPush push = C2CMsgPush.newBuilder()
                .setClientMsgId(ProtoConverterUtil.uuidStringToBytes(clientMsgId))
                .setMsgId(ProtoConverterUtil.snowflakeStringToLong(msgId))
                .setFrom(Long.parseLong(fromId))
                .setTo(Long.parseLong(toId))
                .setFormat(format)
                .setContent(content)
                .setTime(createTime)
                .build();
        boolean online;
        try {
            online = Boolean.TRUE.equals(grpcMessageService.pushC2CMsg(push).join());
        } catch (Exception e) {
            log.warn("[C2C推送] 在线推送异常，转离线补投: msgId={}, to={}", msgId, toId, e);
            online = false;
        }
        if (!online) {
            C2COffLineMsgAO offLine = C2COffLineMsgAO.builder()
                    .clientMsgId(clientMsgId)
                    .fromUserId(fromId)
                    .toUserId(toId)
                    .msgContent(content)
                    .msgFormat(format)
                    .build();
            offLine.setMsgId(msgId);
            offLine.setChatId(chatId);
            offLine.setMsgCreateTime(createTime);
            ClusterEvent event = new ClusterEvent();
            event.setData(JSONUtil.toJsonStr(offLine));
            event.setClusterEventType(ImConstant.ClusterEventTypeConstant.C2C_OFF_LINE_MSG);
            rocketMqProducerWrap.sendClusterEvent(ImConstant.TopicConstant.XZLL_C2CMSG_TOPIC, event, msgId);
        }
        return online;
    }
}
