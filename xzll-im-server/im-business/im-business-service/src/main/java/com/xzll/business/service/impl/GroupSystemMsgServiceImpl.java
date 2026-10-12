package com.xzll.business.service.impl;

import cn.hutool.json.JSONUtil;
import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.business.service.GroupSystemMsgService;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.request.GroupSendMsgAO;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.common.util.ChatIdUtils;
import com.xzll.common.util.msgId.SnowflakeIdService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

/**
 * 群系统消息广播服务实现（feat-group-permissions 2.2）。
 *
 * 复用 GROUP_SEND_MSG(100) + msgFormat=9 通路：构造系统消息 AO → ClusterEvent → RocketMQ。
 */
@Slf4j
@Service
public class GroupSystemMsgServiceImpl implements GroupSystemMsgService {

    private static final int MSG_FORMAT_SYSTEM = 9;

    @Resource
    private SnowflakeIdService snowflakeIdService;

    @Resource
    private RocketMqProducerWrap rocketMqProducerWrap;

    @Override
    public boolean sendSystemMessage(String groupId, String content) {
        try {
            String msgId = snowflakeIdService.generateSimpleMessageId();
            GroupSendMsgAO ao = buildSystemMsg(groupId, content, msgId, System.currentTimeMillis());

            ClusterEvent event = new ClusterEvent();
            event.setClusterEventType(ImConstant.ClusterEventTypeConstant.GROUP_SEND_MSG);
            event.setData(JSONUtil.toJsonStr(ao));

            boolean ok = rocketMqProducerWrap.sendClusterEvent(
                    ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC, event, ao.getChatId());
            log.info("【群系统消息】广播{} - groupId:{}, content:{}",
                    ok ? "成功" : "失败", groupId, content);
            return ok;
        } catch (Exception e) {
            log.error("【群系统消息】广播异常 - groupId:{}, content:{}", groupId, content, e);
            return false;
        }
    }

    /**
     * 构造群系统消息 AO（package-private 便于单测）。
     *
     * @param groupId 群ID
     * @param content 系统消息文本
     * @param msgId   消息ID（外部生成，便于测试注入）
     * @param now     创建时间戳（外部生成，便于测试注入）
     */
    GroupSendMsgAO buildSystemMsg(String groupId, String content, String msgId, long now) {
        GroupSendMsgAO ao = new GroupSendMsgAO();
        ao.setMsgId(msgId);
        ao.setClientMsgId(msgId);
        ao.setGroupId(groupId);
        ao.setFromUserId("0"); // 系统消息，无具体发送者
        ao.setMsgFormat(MSG_FORMAT_SYSTEM);
        ao.setMsgContent(content);
        ao.setMsgCreateTime(now);
        ao.setChatId(ChatIdUtils.buildGroupChatId(ImConstant.DEFAULT_BIZ_TYPE, Long.parseLong(groupId)));
        return ao;
    }
}
