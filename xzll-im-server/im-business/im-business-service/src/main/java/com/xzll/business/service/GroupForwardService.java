package com.xzll.business.service;

import cn.hutool.json.JSONUtil;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.business.dto.request.MergeForwardRequest;
import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.business.repository.ImC2CMsgRecordMongoRepository;
import com.xzll.business.repository.ImGroupMsgRecordMongoRepository;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.entity.ImUserDO;
import com.xzll.common.pojo.request.GroupSendMsgAO;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.common.util.ChatIdUtils;
import com.xzll.common.util.msgId.SnowflakeIdService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.apache.commons.lang3.StringUtils;
import org.springframework.stereotype.Service;

import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Set;
import java.util.UUID;
import java.util.stream.Collectors;

/**
 * 群聊转发 Service（chatType=2 目标）。
 *
 * 复用 {@link GroupSystemMsgService} 同款通路：构造 {@link GroupSendMsgAO} →
 * ClusterEvent(GROUP_SEND_MSG=100) → RocketMQ，由 im-business 落库、im-connect 广播在线成员，
 * 与正常群消息完全一致（含离线会话元数据/MobPush 兜底）。
 *
 * 支持：
 * - 逐条转发：C2C 或群聊源消息 → 群聊目标。
 * - 合并转发：C2C 或群聊源会话 → 群聊目标（msgFormat=11 合并消息）。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class GroupForwardService {

    private static final int MSG_FORMAT_MERGE_FORWARD = 11;
    private static final String DEFAULT_TITLE = "聊天记录";

    private final ImC2CMsgRecordMongoRepository c2cRepository;
    private final ImGroupMsgRecordMongoRepository groupRepository;
    private final GroupMemberService groupMemberService;
    private final RocketMqProducerWrap rocketMqProducerWrap;
    private final SnowflakeIdService snowflakeIdService;
    private final ImUserMapper imUserMapper;

    /**
     * 逐条转发到群聊。
     *
     * @param msgId        源消息ID（C2C 或群聊，msgId 全局唯一）
     * @param targetChatId 目标群会话ID（100-2-{groupId}）
     * @param userId       当前操作用户ID
     * @return 新生成的消息ID
     */
    public String forwardToGroup(String msgId, String targetChatId, String userId) {
        if (StringUtils.isBlank(msgId)) {
            throw new IllegalArgumentException("msgId 不能为空");
        }
        if (StringUtils.isBlank(targetChatId) || !ChatIdUtils.isGroupChat(targetChatId)) {
            throw new IllegalArgumentException("targetChatId 不是群聊会话: " + targetChatId);
        }
        if (StringUtils.isBlank(userId)) {
            throw new IllegalArgumentException("userId 不能为空");
        }

        String groupId = parseGroupId(targetChatId);
        if (!isGroupMember(userId, groupId)) {
            throw new IllegalArgumentException("转发者不是目标群成员，禁止越权转发");
        }

        SourceMessage source = resolveSource(msgId, userId);
        GroupSendMsgAO ao = buildGroupSendAo(targetChatId, groupId, userId, source.content(), source.format(), null);
        publish(ao);

        log.info("[群聊逐条转发] 完成 - sourceMsgId={}, newMsgId={}, targetGroupId={}, fromUserId={}",
                msgId, ao.getMsgId(), groupId, userId);
        return ao.getMsgId();
    }

    /**
     * 合并转发到群聊。
     */
    public String mergeForwardToGroup(MergeForwardRequest request) {
        if (request == null
                || StringUtils.isBlank(request.getSourceChatId())
                || StringUtils.isBlank(request.getTargetChatId())
                || request.getMsgIds() == null || request.getMsgIds().isEmpty()
                || StringUtils.isBlank(request.getUserId())) {
            throw new IllegalArgumentException("合并转发参数不完整");
        }
        if (!ChatIdUtils.isGroupChat(request.getTargetChatId())) {
            throw new IllegalArgumentException("targetChatId 不是群聊会话: " + request.getTargetChatId());
        }

        String targetGroupId = parseGroupId(request.getTargetChatId());
        if (!isGroupMember(request.getUserId(), targetGroupId)) {
            throw new IllegalArgumentException("转发者不是目标群成员，禁止越权转发");
        }

        List<String> msgIdStrs = request.getMsgIds().stream()
                .map(String::valueOf)
                .collect(Collectors.toList());
        List<SourceMessage> sources = resolveSourceMessages(
                request.getSourceChatId(), msgIdStrs, request.getUserId());
        String contentJson = buildMergeContent(request.getSourceChatId(), sources);
        GroupSendMsgAO ao = buildGroupSendAo(
                request.getTargetChatId(), targetGroupId, request.getUserId(), contentJson, MSG_FORMAT_MERGE_FORWARD, null);
        publish(ao);

        log.info("[群聊合并转发] 完成 - sourceChatId={}, targetGroupId={}, newMsgId={}, forwardCount={}",
                request.getSourceChatId(), targetGroupId, ao.getMsgId(), sources.size());
        return ao.getMsgId();
    }

    // ==================== 私有辅助 ====================

    private SourceMessage resolveSource(String msgId, String userId) {
        Optional<ImC2CMsgRecordMongo> c2c = c2cRepository.findByMsgId(msgId);
        if (c2c.isPresent()) {
            ImC2CMsgRecordMongo m = c2c.get();
            validateC2CSourceParticipant(m.getChatId(), userId);
            return new SourceMessage(m.getMsgId(), m.getFromUserId(), m.getMsgContent(), m.getMsgFormat(), m.getMsgCreateTime());
        }
        Optional<ImGroupMsgRecordMongo> group = groupRepository.findByMsgId(msgId);
        if (group.isPresent()) {
            ImGroupMsgRecordMongo m = group.get();
            if (!isGroupMember(userId, m.getGroupId())) {
                throw new IllegalArgumentException("转发者不是源群成员，禁止越权转发");
            }
            return new SourceMessage(m.getMsgId(), m.getFromUserId(), m.getMsgContent(), m.getMsgFormat(), m.getMsgCreateTime());
        }
        throw new IllegalArgumentException("源消息不存在: " + msgId);
    }

    private List<SourceMessage> resolveSourceMessages(String sourceChatId, List<String> msgIds, String userId) {
        List<SourceMessage> result = new ArrayList<>();
        if (ChatIdUtils.isC2CChat(sourceChatId)) {
            validateC2CSourceParticipant(sourceChatId, userId);
            List<ImC2CMsgRecordMongo> msgs = c2cRepository.findByChatIdAndMsgIdIn(sourceChatId, msgIds);
            for (ImC2CMsgRecordMongo m : msgs) {
                result.add(new SourceMessage(m.getMsgId(), m.getFromUserId(), m.getMsgContent(), m.getMsgFormat(), m.getMsgCreateTime()));
            }
        } else if (ChatIdUtils.isGroupChat(sourceChatId)) {
            String sourceGroupId = parseGroupId(sourceChatId);
            if (!isGroupMember(userId, sourceGroupId)) {
                throw new IllegalArgumentException("转发者不是源群成员，禁止越权转发");
            }
            List<ImGroupMsgRecordMongo> msgs = groupRepository.findByChatIdAndMsgIdIn(sourceChatId, msgIds);
            for (ImGroupMsgRecordMongo m : msgs) {
                result.add(new SourceMessage(m.getMsgId(), m.getFromUserId(), m.getMsgContent(), m.getMsgFormat(), m.getMsgCreateTime()));
            }
        } else {
            throw new IllegalArgumentException("sourceChatId 不是有效会话: " + sourceChatId);
        }
        if (result.isEmpty()) {
            throw new IllegalArgumentException("未找到要转发的消息");
        }
        return result;
    }

    private void validateC2CSourceParticipant(String chatId, String userId) {
        if (!ChatIdUtils.isC2CChat(chatId)) {
            throw new IllegalArgumentException("源消息不是单聊会话: " + chatId);
        }
        ChatIdUtils.ChatIdInfo info = ChatIdUtils.parseChatId(chatId);
        if (!userId.equals(String.valueOf(info.getUserId1()))
                && !userId.equals(String.valueOf(info.getUserId2()))) {
            throw new IllegalArgumentException("转发者不是源会话参与者，禁止越权转发");
        }
    }

    private GroupSendMsgAO buildGroupSendAo(String chatId, String groupId, String userId,
                                            String content, Integer format, String replyContent) {
        GroupSendMsgAO ao = new GroupSendMsgAO();
        ao.setMsgId(snowflakeIdService.generateSimpleMessageId());
        // 必须保留横线：群消息 ACK/推送链路按 UUID 解析 clientMsgId
        ao.setClientMsgId(UUID.randomUUID().toString());
        ao.setFromUserId(userId);
        ao.setGroupId(groupId);
        ao.setChatId(chatId);
        ao.setMsgFormat(format);
        ao.setMsgContent(content);
        ao.setMsgCreateTime(System.currentTimeMillis());
        return ao;
    }

    private void publish(GroupSendMsgAO ao) {
        ClusterEvent event = new ClusterEvent();
        event.setClusterEventType(ImConstant.ClusterEventTypeConstant.GROUP_SEND_MSG);
        event.setData(JSONUtil.toJsonStr(ao));
        boolean ok = rocketMqProducerWrap.sendClusterEvent(
                ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC, event, ao.getChatId());
        if (!ok) {
            throw new IllegalArgumentException("转发消息发送失败");
        }
    }

    private String buildMergeContent(String sourceChatId, List<SourceMessage> sources) {
        Set<String> fromUserIds = sources.stream()
                .map(SourceMessage::fromUserId)
                .filter(StringUtils::isNotBlank)
                .collect(Collectors.toSet());
        Map<String, String> nicknameMap = loadNicknames(fromUserIds);

        List<Map<String, Object>> messageItems = new ArrayList<>(sources.size());
        for (SourceMessage s : sources) {
            Map<String, Object> item = new LinkedHashMap<>();
            item.put("nickname", resolveNickname(s.fromUserId(), nicknameMap));
            item.put("content", s.content());
            item.put("msgId", s.msgId());
            item.put("fromUserId", s.fromUserId());
            item.put("msgFormat", s.format());
            item.put("timestamp", s.createTime());
            messageItems.add(item);
        }

        Map<String, Object> contentObj = new LinkedHashMap<>();
        contentObj.put("title", DEFAULT_TITLE);
        contentObj.put("msgCount", messageItems.size());
        contentObj.put("messages", messageItems);
        contentObj.put("sourceChatId", sourceChatId);
        return JSONUtil.toJsonStr(contentObj);
    }

    private Map<String, String> loadNicknames(Set<String> userIds) {
        if (userIds == null || userIds.isEmpty()) {
            return Collections.emptyMap();
        }
        List<ImUserDO> users = imUserMapper.selectList(
                Wrappers.lambdaQuery(ImUserDO.class).in(ImUserDO::getUserId, userIds));
        if (users == null || users.isEmpty()) {
            return Collections.emptyMap();
        }
        Map<String, String> map = new HashMap<>(users.size());
        for (ImUserDO u : users) {
            String name = StringUtils.isNotBlank(u.getUserFullName())
                    ? u.getUserFullName()
                    : u.getUserName();
            map.put(u.getUserId(), name != null ? name : "");
        }
        return map;
    }

    private String resolveNickname(String userId, Map<String, String> nicknameMap) {
        if (StringUtils.isBlank(userId)) {
            return "";
        }
        String name = nicknameMap.get(userId);
        return StringUtils.isNotBlank(name) ? name : userId;
    }

    private boolean isGroupMember(String userId, String groupId) {
        try {
            return groupMemberService.selectGroupIdsByUserId(userId).contains(groupId);
        } catch (Exception e) {
            log.error("[群聊转发] 校验群成员失败 - userId:{}, groupId:{}", userId, groupId, e);
            return false;
        }
    }

    private String parseGroupId(String chatId) {
        int idx = chatId.indexOf("-2-");
        return chatId.substring(idx + 3);
    }

    /** 转发源消息的轻量快照（C2C/群聊实体字段子集） */
    private record SourceMessage(String msgId, String fromUserId, String content, Integer format, Long createTime) {
    }
}
