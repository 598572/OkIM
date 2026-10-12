package com.xzll.business.service.impl;

import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.entity.mongo.ImGroupMemberReadWatermark;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.common.pojo.entity.ImUserDO;
import com.xzll.business.repository.ImGroupMsgRecordMongoRepository;
import com.xzll.business.service.ImGroupMsgRecordService;
import com.xzll.common.constant.MsgStatusEnum;
import com.xzll.common.pojo.request.GroupAckMsgAO;
import com.xzll.common.pojo.request.GroupSendMsgAO;
import com.xzll.common.pojo.request.GroupWithdrawMsgAO;
import lombok.extern.slf4j.Slf4j;
import org.apache.commons.lang3.StringUtils;
import org.springframework.data.domain.Sort;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Criteria;
import org.springframework.data.mongodb.core.query.Query;
import org.springframework.data.mongodb.core.query.Update;
import org.springframework.stereotype.Service;

import jakarta.annotation.Resource;
import java.util.*;
import java.util.stream.Collectors;

/**
 * @Author: hzz
 * @Date: 2026/04/28
 * @Description: 群聊消息记录 MongoDB 服务实现
 */
@Service
@Slf4j
public class ImGroupMsgRecordMongoServiceImpl implements ImGroupMsgRecordService {

    private static final long WITHDRAW_TIME_LIMIT_MS = 2 * 60 * 1000L;

    @Resource
    private ImGroupMsgRecordMongoRepository mongoRepository;

    @Resource
    private MongoTemplate mongoTemplate;

    @Resource
    private com.xzll.business.service.ImGroupMsgReadWatermarkService readWatermarkService;

    @Resource
    private ImGroupMemberMapper imGroupMemberMapper;

    @Resource
    private ImUserMapper imUserMapper;

    @Override
    public com.xzll.business.service.C2CSaveResult saveGroupMsg(GroupSendMsgAO dto) {
        if (StringUtils.isBlank(dto.getChatId())) {
            log.error("保存群消息失败：分片键chatId不能为空, msgId={}", dto.getMsgId());
            return com.xzll.business.service.C2CSaveResult.FAILED;
        }

        log.debug("保存群消息到MongoDB: chatId={}, msgId={}, groupId={}, format={}",
            dto.getChatId(), dto.getMsgId(), dto.getGroupId(), dto.getMsgFormat());

        try {
            ImGroupMsgRecordMongo entity = new ImGroupMsgRecordMongo();
            entity.setChatId(dto.getChatId());
            entity.setMsgId(dto.getMsgId());
            entity.setFromUserId(dto.getFromUserId());
            entity.setGroupId(dto.getGroupId());
            entity.setClientMsgId(dto.getClientMsgId());
            entity.setMemberCount(dto.getMemberCount());
            entity.setAtUserIds(dto.getAtUserIds());
            entity.setAtAll(dto.getAtAll());
            entity.setReplyToMsgId(dto.getReplyToMsgId());
            entity.setReplyToContent(dto.getReplyToContent());
            entity.setReplyToUserId(dto.getReplyToUserId());
            entity.setReplyToNickname(dto.getReplyToNickname());
            entity.setGroupName(dto.getGroupName());
            entity.setFromNickname(dto.getFromNickname());
            entity.setFromAvatar(dto.getFromAvatar());
            // 客户端群发送 proto 不带昵称：历史/推送需要发送者昵称，
            // 保存时从用户表补一次（userFullName > userName），避免进群首帧名称闪烁。
            if (StringUtils.isBlank(entity.getFromNickname())
                    && StringUtils.isNotBlank(dto.getFromUserId())
                    ) {
                ImUserDO sender = imUserMapper.selectOne(
                        new com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper<ImUserDO>()
                                .eq(ImUserDO::getUserId, dto.getFromUserId())
                                .last("limit 1"));
                if (sender != null) {
                    entity.setFromNickname(StringUtils.isNotBlank(sender.getUserFullName())
                            ? sender.getUserFullName()
                            : StringUtils.isNotBlank(sender.getUserName()) ? sender.getUserName() : dto.getFromUserId());
                }
            }
            entity.setMsgFormat(dto.getMsgFormat());
            entity.setMsgContent(dto.getMsgContent());
            entity.setMsgCreateTime(dto.getMsgCreateTime());
            entity.setMsgStatus(MsgStatusEnum.MsgStatus.SERVER_RECEIVED.getCode());
            entity.setRetryCount(0);
            entity.setWithdrawFlag(MsgStatusEnum.MsgWithdrawStatus.NO.getCode());
            entity.setCreateTime(new Date());
            entity.setUpdateTime(new Date());
            entity.buildId();

            // ch08批B1审查(P1-7)：insert-if-absent——顺序消费重放/重平衡重投不得把已读/撤回终态
            // 文档整篇重置回初始态（与 C2C saveC2CMsg 同病灶同修）
            try {
                mongoTemplate.insert(entity);
            } catch (org.springframework.dao.DuplicateKeyException e) {
                log.debug("群消息已存在（幂等重复消费）: chatId={}, msgId={}", dto.getChatId(), dto.getMsgId());
                return com.xzll.business.service.C2CSaveResult.ALREADY_EXISTS;
            }

            log.debug("群消息保存到MongoDB成功: chatId={}, msgId={}, groupId={}",
                dto.getChatId(), dto.getMsgId(), dto.getGroupId());
            return com.xzll.business.service.C2CSaveResult.INSERTED;
        } catch (Exception e) {
            log.error("保存群消息到MongoDB失败: chatId={}, msgId={}", dto.getChatId(), dto.getMsgId(), e);
            return com.xzll.business.service.C2CSaveResult.FAILED;
        }
    }

    @Override
    public boolean updateGroupMsgAckStatus(GroupAckMsgAO ackMsgAO) {
        try {
            log.debug("更新群消息ACK状态 - userId:{}, groupId:{}, msgId:{}, status:{}",
                ackMsgAO.getUserId(), ackMsgAO.getGroupId(), ackMsgAO.getMsgId(), ackMsgAO.getMsgStatus());

            String msgId = ackMsgAO.getMsgId();
            Integer targetStatus = ackMsgAO.getMsgStatus() != null ? ackMsgAO.getMsgStatus() : 4;

            Query query = new Query(Criteria.where("msgId").is(msgId));
            Update update = new Update()
                    .set("msgStatus", targetStatus)
                    .set("updateTime", new Date());

            mongoTemplate.updateFirst(query, update, ImGroupMsgRecordMongo.class);

            log.debug("群消息ACK状态更新完成 - msgId:{}, userId:{}, status:{}",
                msgId, ackMsgAO.getUserId(), targetStatus);
            return true;
        } catch (Exception e) {
            log.error("更新群消息ACK状态异常 - msgId:{}, userId:{}",
                ackMsgAO.getMsgId(), ackMsgAO.getUserId(), e);
            return false;
        }
    }

    @Override
    public boolean updateGroupMsgWithdrawStatus(GroupWithdrawMsgAO withdrawMsgAO) {
        try {
            log.debug("处理群撤回消息开始 - fromUserId:{}, groupId:{}, msgId:{}, isAdmin:{}",
                withdrawMsgAO.getFromUserId(), withdrawMsgAO.getGroupId(),
                withdrawMsgAO.getMsgId(), withdrawMsgAO.getIsAdmin());

            String msgId = withdrawMsgAO.getMsgId();

            // 1. 查询原始消息
            Query findQuery = new Query(Criteria.where("msgId").is(msgId));
            ImGroupMsgRecordMongo originalMsg = mongoTemplate.findOne(findQuery, ImGroupMsgRecordMongo.class);

            if (originalMsg == null) {
                log.error("群撤回消息不存在 - msgId:{}, 跳过处理", msgId);
                return false;
            }

            // 2. 2分钟时间限制校验
            if (originalMsg.getMsgCreateTime() != null && originalMsg.getMsgCreateTime() > 0) {
                long elapsed = System.currentTimeMillis() - originalMsg.getMsgCreateTime();
                if (elapsed > WITHDRAW_TIME_LIMIT_MS) {
                    log.warn("【消费端校验】消息超过2分钟不可撤回 - msgId:{}, elapsed:{}ms", msgId, elapsed);
                    return false;
                }
            }

            // 3. 发送者校验
            String operatorUserId = withdrawMsgAO.getFromUserId();
            String originalFromUserId = originalMsg.getFromUserId();
            boolean isAdminWithdraw = Boolean.TRUE.equals(withdrawMsgAO.getIsAdmin());

            // SEC-18 纵深(3c)/SEC-19：isAdmin 为 connect 侧不可信标志（跨信任域）——
            // 消费端自查操作者在群内真实角色（memberRole：1-群主，2-管理员，3-普通成员），
            // 查询失败/非管理角色 → fail-closed 按普通成员处理
            if (isAdminWithdraw && !isOperatorAdmin(withdrawMsgAO.getGroupId(), operatorUserId)) {
                log.warn("【SEC-19 纵深】isAdmin 标志未被群角色证实，按普通成员校验 - operator:{}, groupId:{}, msgId:{}",
                        operatorUserId, withdrawMsgAO.getGroupId(), msgId);
                isAdminWithdraw = false;
            }

            if (!isAdminWithdraw && !operatorUserId.equals(originalFromUserId)) {
                log.error("【安全校验失败】普通成员尝试撤回他人消息 - operator:{}, originalFrom:{}, msgId:{}",
                    operatorUserId, originalFromUserId, msgId);
                return false;
            }

            // 4. 更新消息状态
            Query updateQuery = new Query(Criteria.where("msgId").is(msgId));
            Update update = new Update()
                    .set("msgStatus", 5)
                    .set("withdrawFlag", 1)
                    .set("updateTime", new Date());

            mongoTemplate.updateFirst(updateQuery, update, ImGroupMsgRecordMongo.class);

            log.debug("群撤回消息处理完成 - msgId:{}, operator:{}, isAdmin:{}", msgId, operatorUserId, isAdminWithdraw);
            return true;
        } catch (Exception e) {
            log.error("处理群撤回消息异常 - msgId:{}", withdrawMsgAO.getMsgId(), e);
            return false;
        }
    }

    /**
     * SEC-18 纵深(3c)/SEC-19：自查操作者在群内真实角色（群成员表直查，与既有成员能力同源）。
     * memberRole：1-群主，2-管理员，3-普通成员；查询异常/成员不存在/非管理角色 → false（fail-closed）。
     */
    private boolean isOperatorAdmin(String groupId, String userId) {
        try {
            if (StringUtils.isBlank(groupId) || StringUtils.isBlank(userId)) {
                return false;
            }
            ImGroupMember member = imGroupMemberMapper.selectOne(
                    new com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper<ImGroupMember>()
                            .eq(ImGroupMember::getGroupId, groupId)
                            .eq(ImGroupMember::getUserId, userId));
            return member != null && member.getMemberRole() != null
                    && (member.getMemberRole() == 1 || member.getMemberRole() == 2);
        } catch (Exception e) {
            log.error("【SEC-19 纵深】群成员角色查询失败，按非管理员处理（fail-closed） - groupId:{}, userId:{}",
                    groupId, userId, e);
            return false;
        }
    }

    @Override
    public ImGroupMsgRecordMongo getGroupMessageByMsgId(String chatId, String msgId) {
        if (StringUtils.isBlank(chatId) || StringUtils.isBlank(msgId)) {
            return null;
        }

        try {
            String documentId = chatId + "_" + msgId;
            return mongoRepository.findById(documentId).orElse(null);
        } catch (Exception e) {
            log.error("查询群消息失败: chatId={}, msgId={}", chatId, msgId, e);
            return null;
        }
    }

    @Override
    public Map<String, ImGroupMsgRecordMongo> batchGetLastMessages(Map<String, String> chatMsgIds) {
        Map<String, ImGroupMsgRecordMongo> result = new HashMap<>();
        if (chatMsgIds == null || chatMsgIds.isEmpty()) {
            return result;
        }

        try {
            List<String> documentIds = chatMsgIds.entrySet().stream()
                    .filter(e -> StringUtils.isNotBlank(e.getKey()) && StringUtils.isNotBlank(e.getValue()))
                    .map(e -> e.getKey() + "_" + e.getValue())
                    .collect(Collectors.toList());

            List<ImGroupMsgRecordMongo> records = (List<ImGroupMsgRecordMongo>) mongoRepository.findAllById(documentIds);
            for (ImGroupMsgRecordMongo record : records) {
                result.put(record.getChatId(), record);
            }
        } catch (Exception e) {
            log.error("批量查询群消息失败", e);
        }

        return result;
    }

    @Override
    public Map<String, ImGroupMsgRecordMongo> batchGetLastMessagesByChatIds(List<String> chatIds) {
        Map<String, ImGroupMsgRecordMongo> result = new HashMap<>();
        if (chatIds == null || chatIds.isEmpty()) {
            return result;
        }

        try {
            for (String chatId : chatIds) {
                if (StringUtils.isNotBlank(chatId)) {
                    Optional<ImGroupMsgRecordMongo> lastMsg = mongoRepository
                            .findFirstByChatIdOrderByMsgCreateTimeDesc(chatId);
                    lastMsg.ifPresent(msg -> result.put(chatId, msg));
                }
            }
        } catch (Exception e) {
            log.error("批量查询群会话最新消息失败", e);
        }

        return result;
    }

    @Override
    public Map<String, Object> queryGroupChatHistory(String chatId, String lastMsgId, int pageSize, String userId, Boolean reverse) {
        return queryGroupChatHistory(chatId, lastMsgId, pageSize, userId, reverse, null, false);
    }

    @Override
    public Map<String, Object> queryGroupChatHistory(String chatId, String lastMsgId, int pageSize, String userId, Boolean reverse, Long clearAfterTime) {
        return queryGroupChatHistory(chatId, lastMsgId, pageSize, userId, reverse, clearAfterTime, false);
    }

    @Override
    public Map<String, Object> queryGroupChatHistory(String chatId, String lastMsgId, int pageSize, String userId, Boolean reverse, Long clearAfterTime, boolean includeAnchor) {
        boolean isReverse = (reverse == null) || reverse;

        Query query = new Query(Criteria.where("chatId").is(chatId));

        // 清空水位过滤（走查 7 轮，仅清自己视角）
        if (clearAfterTime != null) {
            query.addCriteria(Criteria.where("msgCreateTime").gt(clearAfterTime));
        }

        // 游标分页
        ImGroupMsgRecordMongo lastMsg = null;
        if (StringUtils.isNotBlank(lastMsgId)) {
            Query lastMsgQuery = new Query(Criteria.where("chatId").is(chatId).and("msgId").is(lastMsgId));
            lastMsg = mongoTemplate.findOne(lastMsgQuery, ImGroupMsgRecordMongo.class);
            if (lastMsg != null && lastMsg.getMsgCreateTime() != null) {
                Long lastTime = lastMsg.getMsgCreateTime();
                String lastMessageId = lastMsg.getMsgId();
                if (isReverse) {
                    query.addCriteria(new Criteria().orOperator(
                            Criteria.where("msgCreateTime").lt(lastTime),
                            Criteria.where("msgCreateTime").is(lastTime).and("msgId").lt(lastMessageId)
                    ));
                } else {
                    query.addCriteria(new Criteria().orOperator(
                            Criteria.where("msgCreateTime").gt(lastTime),
                            Criteria.where("msgCreateTime").is(lastTime).and("msgId").gt(lastMessageId)
                    ));
                }
            }
        }

        Sort sort = isReverse
                ? Sort.by(Sort.Direction.DESC, "msgCreateTime", "msgId")
                : Sort.by(Sort.Direction.ASC, "msgCreateTime", "msgId");
        query.with(sort);
        query.limit(pageSize + 1);

        List<ImGroupMsgRecordMongo> messages = mongoTemplate.find(query, ImGroupMsgRecordMongo.class);

        boolean hasMore = messages.size() > pageSize;
        if (hasMore) {
            messages = messages.subList(0, pageSize);
        }

        // 引用/收藏跳转（jumpToMessage）：锚点分页游标严格排除锚点本身，客户端又没有
        // 锚点副本时（助手引用只有 msgId），目标消息永远进不了列表→定位必失败。
        // includeAnchor=true 时把锚点消息补进本页头部（不占分页额度）；清空水位同样
        // 适用于锚点——水位前的历史不得借跳转绕过。
        boolean anchorAboveWatermark = clearAfterTime == null
                || lastMsg == null
                || lastMsg.getMsgCreateTime() == null
                || lastMsg.getMsgCreateTime() > clearAfterTime;
        if (includeAnchor && lastMsg != null && anchorAboveWatermark) {
            messages.add(0, lastMsg);
        }

        // feat-group-read-count：一次查出整群已读水位线，批量算每条消息 readCount（避免 N+1）
        String groupId = messages.isEmpty() ? null : messages.get(0).getGroupId();
        List<ImGroupMemberReadWatermark> watermarks = groupId != null
                ? readWatermarkService.findByGroupId(groupId)
                : Collections.emptyList();

        // 存量消息未存发送者昵称：一次查用户表，批量补昵称（userFullName > userName，避免每条 N+1）
        Map<String, String> senderNicknames = new HashMap<>();
        {
            List<String> senderIds = messages.stream()
                    .map(ImGroupMsgRecordMongo::getFromUserId)
                    .filter(StringUtils::isNotBlank)
                    .distinct()
                    .collect(Collectors.toList());
            if (!senderIds.isEmpty()) {
                // 注意：ImUserDO 主键是自增 id，selectBatchIds 按主键查 userId 会查不到；
                // 必须按业务键 userId 查（in 查询）。
                List<ImUserDO> users = imUserMapper.selectList(
                        new com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper<ImUserDO>()
                                .in(ImUserDO::getUserId, senderIds));
                for (ImUserDO u : users) {
                    if (StringUtils.isBlank(u.getUserId())) continue;
                    senderNicknames.put(u.getUserId(),
                            StringUtils.isNotBlank(u.getUserFullName()) ? u.getUserFullName()
                                    : StringUtils.isNotBlank(u.getUserName()) ? u.getUserName() : u.getUserId());
                }
            }
        }

        // 转换为 Map 列表（兼容现有 API 返回格式）
        List<Map<String, Object>> messageList = messages.stream()
                .map(msg -> convertToMap(msg, watermarks, senderNicknames))
                .collect(Collectors.toList());

        Map<String, Object> result = new LinkedHashMap<>();
        result.put("messages", messageList);
        result.put("hasMore", hasMore);
        result.put("pageSize", pageSize);
        log.debug("群历史查询完成 - chatId:{}, messages:{}, 昵称映射:{}",
                chatId, messageList.size(), senderNicknames);
        return result;
    }

    @Override
    public Map<String, Object> queryGroupReadCountMessages(String chatId, String fromMsgId, String toMsgId, int limit) {
        // msgId 为 19 位雪花 ID 定长数字字符串，字典序与数值序一致，gte/lte 安全。
        Query query = new Query(Criteria.where("chatId").is(chatId)
                .and("msgFormat").ne(9) // 系统消息无已读概念，与 findCoveredSenders 口径一致
                .and("msgId").gte(fromMsgId).lte(toMsgId));
        query.with(Sort.by(Sort.Direction.ASC, "msgCreateTime", "msgId"));
        query.limit(limit + 1);

        List<ImGroupMsgRecordMongo> messages = mongoTemplate.find(query, ImGroupMsgRecordMongo.class);
        boolean hasMore = messages.size() > limit;
        if (hasMore) {
            messages = messages.subList(0, limit);
        }

        Map<String, Object> result = new LinkedHashMap<>();
        result.put("messages", messages);
        result.put("hasMore", hasMore);
        return result;
    }

    @Override
    public List<String> findCoveredSenders(String groupId, long lastReadMsgId, String excludeUserId) {
        String chatId = "100-2-" + groupId;
        // msgId 在 Mongo 中是字符串字段（实体 String），必须用 $toLong 转数值比较，
        // 否则 BSON 类型序（数字<字符串）导致 $lte 永远查不到任何文档。
        List<org.bson.Document> pipeline = new ArrayList<>();
        pipeline.add(new org.bson.Document("$match", new org.bson.Document("chatId", chatId)
                .append("fromUserId", new org.bson.Document("$ne", excludeUserId))
                .append("msgFormat", new org.bson.Document("$ne", 9))
                .append("$expr", new org.bson.Document("$lte",
                        List.of(new org.bson.Document("$toLong", "$msgId"), lastReadMsgId)))));
        pipeline.add(new org.bson.Document("$group",
                new org.bson.Document("_id", "$fromUserId")));

        List<org.bson.Document> rows = mongoTemplate
                .getCollection("im_group_msg_record")
                .aggregate(pipeline, org.bson.Document.class)
                .into(new ArrayList<>());
        return rows.stream()
                .map(doc -> doc.getString("_id"))
                .filter(Objects::nonNull)
                .collect(Collectors.toList());
    }

    Map<String, Object> convertToMap(ImGroupMsgRecordMongo msg,
            List<ImGroupMemberReadWatermark> watermarks,
            Map<String, String> senderNicknames) {
        Map<String, Object> map = new LinkedHashMap<>();
        map.put("id", msg.getId());
        map.put("chatId", msg.getChatId());
        map.put("msgId", msg.getMsgId());
        map.put("fromUserId", msg.getFromUserId());
        map.put("groupId", msg.getGroupId());
        map.put("clientMsgId", msg.getClientMsgId());
        map.put("msgFormat", msg.getMsgFormat());
        map.put("msgContent", msg.getMsgContent());
        map.put("msgCreateTime", msg.getMsgCreateTime());
        map.put("msgStatus", msg.getMsgStatus());
        map.put("withdrawFlag", msg.getWithdrawFlag());
        map.put("memberCount", msg.getMemberCount());
        map.put("groupName", msg.getGroupName());
        String fromNickname = msg.getFromNickname();
        if (StringUtils.isBlank(fromNickname) && senderNicknames != null) {
            fromNickname = senderNicknames.get(msg.getFromUserId());
        }
        map.put("fromNickname", fromNickname);
        map.put("fromAvatar", msg.getFromAvatar());
        // 引用回复（群链路）：按 SDK _parseReplyInfoFromJson 契约输出嵌套 replyInfo
        if (StringUtils.isNotBlank(msg.getReplyToMsgId())) {
            Map<String, Object> reply = new LinkedHashMap<>();
            reply.put("replyMsgId", msg.getReplyToMsgId());
            reply.put("replyContent", msg.getReplyToContent());
            reply.put("replyFrom", msg.getReplyToUserId());
            reply.put("replyFromNickname", msg.getReplyToNickname());
            map.put("replyInfo", reply);
        }
        // feat-group-read-count：已读人数（排除发送者自己）
        map.put("readCount", readWatermarkService.countReadFromWatermarks(
                watermarks, parseMsgIdLong(msg.getMsgId()), msg.getFromUserId()));
        if (msg.getCreateTime() != null) {
            map.put("createTime", msg.getCreateTime().getTime());
        }
        if (msg.getUpdateTime() != null) {
            map.put("updateTime", msg.getUpdateTime().getTime());
        }
        return map;
    }

    /** msgId（雪花ID 字符串）安全转 long；无法解析时返回 Long.MAX_VALUE（保守计 0 人已读） */
    private long parseMsgIdLong(String msgId) {
        if (msgId == null || msgId.isEmpty()) {
            return Long.MAX_VALUE;
        }
        try {
            return Long.parseLong(msgId);
        } catch (NumberFormatException e) {
            return Long.MAX_VALUE;
        }
    }
}
