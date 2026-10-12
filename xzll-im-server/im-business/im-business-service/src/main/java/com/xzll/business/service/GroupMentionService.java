package com.xzll.business.service;

import cn.hutool.json.JSONUtil;
import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.rocketmq.ClusterEvent;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import jakarta.annotation.Resource;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * @Author: hzz
 * @Date: 2026-04-14
 * @Description: 群@成员通知服务
 *
 * 核心职责：
 * 1. 从消息内容中提取被@的用户ID列表
 * 2. 给被@的人发送特殊推送通知（mention=true）
 */
@Slf4j
@Service
public class GroupMentionService {

    private static final String TAG = "[群@成员服务]_";

    /**
     * 匹配 @userId 格式的正则表达式
     * 支持格式：@1234567890 （@后面跟数字用户ID）
     */
    private static final Pattern MENTION_PATTERN = Pattern.compile("@([0-9]+)");

    @Resource
    private RocketMqProducerWrap rocketMqProducerWrap;

    /**
     * 从消息内容中提取被@的用户ID列表
     *
     * @param content 消息内容
     * @return 被@的用户ID列表（去重）
     */
    public List<String> extractMentionedUserIds(String content) {
        List<String> mentionedUserIds = new ArrayList<>();
        if (content == null || content.trim().isEmpty()) {
            return mentionedUserIds;
        }

        try {
            Matcher matcher = MENTION_PATTERN.matcher(content);
            while (matcher.find()) {
                String userId = matcher.group(1);
                // 去重
                if (!mentionedUserIds.contains(userId)) {
                    mentionedUserIds.add(userId);
                }
            }

            log.debug("{}从消息内容中提取到@成员 - count:{}, content长度:{}", TAG, mentionedUserIds.size(), content.length());

        } catch (Exception e) {
            log.error("{}提取@成员失败", TAG, e);
        }

        return mentionedUserIds;
    }

    /**
     * 给被@的成员发送特殊推送通知
     *
     * 推送内容包含 mention=true 标记，客户端据此展示特殊提醒
     *
     * @param groupId        群ID
     * @param msgId          消息ID
     * @param fromUserId     发送者ID
     * @param mentionedUserIds 被@的用户ID列表
     */
    public void notifyMentionedUsers(String groupId, String msgId, String fromUserId, List<String> mentionedUserIds) {
        if (mentionedUserIds == null || mentionedUserIds.isEmpty()) {
            log.debug("{}无需通知@成员 - groupId:{}, msgId:{}", TAG, groupId, msgId);
            return;
        }

        log.info("{}开始通知@成员 - groupId:{}, msgId:{}, mentionCount:{}",
                TAG, groupId, msgId, mentionedUserIds.size());

        try {
            for (String mentionedUserId : mentionedUserIds) {
                // 跳过自己@自己的情况
                if (mentionedUserId.equals(fromUserId)) {
                    continue;
                }

                // 构建提及通知事件
                MentionNotifyEvent event = new MentionNotifyEvent();
                event.setGroupId(groupId);
                event.setMsgId(msgId);
                event.setFromUserId(fromUserId);
                event.setMentionedUserId(mentionedUserId);
                event.setMention(true);

                ClusterEvent clusterEvent = new ClusterEvent();
                clusterEvent.setData(JSONUtil.toJsonStr(event));
                clusterEvent.setClusterEventType(ImConstant.ClusterEventTypeConstant.GROUP_SEND_MSG);

                boolean sendResult = rocketMqProducerWrap.sendClusterEvent(
                        ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC, clusterEvent, msgId);

                if (!sendResult) {
                    log.warn("{}通知@成员失败 - groupId:{}, mentionedUserId:{}", TAG, groupId, mentionedUserId);
                } else {
                    log.debug("{}通知@成员成功 - groupId:{}, mentionedUserId:{}", TAG, groupId, mentionedUserId);
                }
            }

            log.info("{}通知@成员完成 - groupId:{}, msgId:{}, notified:{}",
                    TAG, groupId, msgId, mentionedUserIds.size());

        } catch (Exception e) {
            log.error("{}通知@成员异常 - groupId:{}, msgId:{}", TAG, groupId, msgId, e);
        }
    }

    /**
     * 处理群消息中的@成员
     * 便捷方法：提取@成员 + 发送通知
     *
     * @param groupId    群ID
     * @param msgId      消息ID
     * @param fromUserId 发送者ID
     * @param content    消息内容
     */
    public void handleGroupMention(String groupId, String msgId, String fromUserId, String content) {
        List<String> mentionedUserIds = extractMentionedUserIds(content);
        if (!mentionedUserIds.isEmpty()) {
            notifyMentionedUsers(groupId, msgId, fromUserId, mentionedUserIds);
        }
    }

    /**
     * @成员通知事件内部类
     */
    @lombok.Data
    public static class MentionNotifyEvent {
        private String groupId;
        private String msgId;
        private String fromUserId;
        private String mentionedUserId;
        private boolean mention;
    }
}
