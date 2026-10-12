package com.xzll.business.service;

import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.entity.mongo.ImGroupMemberReadWatermark;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.common.pojo.entity.ImUserDO;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.apache.commons.lang3.StringUtils;
import org.springframework.stereotype.Service;

import java.util.*;
import java.util.stream.Collectors;

/**
 * 群聊历史记录 Service
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class GroupChatHistoryService {

    private final ImGroupMsgRecordService imGroupMsgRecordService;
    private final GroupMemberService groupMemberService;
    private final ImGroupMsgReadWatermarkService readWatermarkService;
    private final ImGroupMemberMapper imGroupMemberMapper;
    private final ImUserMapper imUserMapper;
    private final ConversationSettingsService conversationSettingsService;

    @org.springframework.beans.factory.annotation.Value("${minio.file.upload.base-url:http://localhost:8080/im-business/api/file/}")
    private String fileBaseUrl;

    /**
     * 查询群聊历史记录
     * @param chatId 群聊chatId (100-2-{groupId})
     * @param lastMsgId 上一页最后一条消息ID（分页游标）
     * @param pageSize 每页条数
     * @param userId 当前请求用户ID，用于校验群成员身份
     * @param reverse true=查更旧的消息（默认，向上翻页），false=查更新的消息（增量同步）
     */
    public Map<String, Object> queryGroupHistory(String chatId, String lastMsgId, int pageSize, String userId, Boolean reverse) {
        return queryGroupHistory(chatId, lastMsgId, pageSize, userId, reverse, false);
    }

    /**
     * @param includeAnchor true 时把 lastMsgId 指向的锚点消息补进本页头部
     *                      （引用/收藏跳转：客户端无锚点副本时定位目标必需）
     */
    public Map<String, Object> queryGroupHistory(String chatId, String lastMsgId, int pageSize, String userId, Boolean reverse, boolean includeAnchor) {
        // 校验请求用户是否为该群成员，防止越权查看群聊历史
        if (userId != null && chatId != null && chatId.startsWith("100-2-")) {
            String groupId = chatId.substring("100-2-".length());
            List<String> userGroupIds = groupMemberService.selectGroupIdsByUserId(userId);
            if (!userGroupIds.contains(groupId)) {
                log.warn("用户非群成员，拒绝查询群聊历史 - userId:{}, groupId:{}", userId, groupId);
                Map<String, Object> denyResult = new LinkedHashMap<>();
                denyResult.put("messages", Collections.emptyList());
                denyResult.put("hasMore", false);
                denyResult.put("pageSize", pageSize);
                denyResult.put("error", "您不是该群成员，无权查看群聊历史");
                return denyResult;
            }
        }

        // 清空记录水位过滤：只返回 clearTime 之后的消息（走查 7 轮，仅清自己视角）
        Long clearTime = conversationSettingsService.getClearTime(userId, chatId);
        return imGroupMsgRecordService.queryGroupChatHistory(chatId, lastMsgId, pageSize, userId, reverse, clearTime, includeAnchor);
    }

    /**
     * 查询某条群消息的已读/未读成员名单（feat-group-read-count，钉钉模式详情页）。
     *
     * @param chatId 群聊 chatId（100-2-groupId）
     * @param msgId  目标消息 msgId
     * @return {readCount, unreadCount, memberCount, readUsers:[{userId,nickname}], unreadUsers:[...]}
     */
    public Map<String, Object> getReadDetail(String chatId, String msgId) {
        Map<String, Object> result = new LinkedHashMap<>();
        if (chatId == null || !chatId.startsWith("100-2-") || msgId == null) {
            result.put("readCount", 0);
            result.put("unreadCount", 0);
            result.put("memberCount", 0);
            result.put("readUsers", Collections.emptyList());
            result.put("unreadUsers", Collections.emptyList());
            return result;
        }
        String groupId = chatId.substring("100-2-".length());
        ImGroupMsgRecordMongo msg = imGroupMsgRecordService.getGroupMessageByMsgId(chatId, msgId);
        String fromUserId = msg != null ? msg.getFromUserId() : null;
        int memberCount = (msg != null && msg.getMemberCount() != null) ? msg.getMemberCount() : 0;

        List<ImGroupMember> members = imGroupMemberMapper.selectMembersByGroupId(groupId);
        // 群成员表 nickname 通常为空：批量查用户表补昵称/头像（userFullName > userName）
        Map<String, ImUserDO> userMap = new HashMap<>();
        if (!members.isEmpty()) {
            List<String> userIds = members.stream()
                    .map(ImGroupMember::getUserId)
                    .filter(Objects::nonNull)
                    .distinct()
                    .collect(Collectors.toList());
            if (!userIds.isEmpty()) {
                for (ImUserDO u : imUserMapper.selectList(
                        new LambdaQueryWrapper<ImUserDO>().in(ImUserDO::getUserId, userIds))) {
                    userMap.put(u.getUserId(), u);
                }
            }
        }
        List<String> readUserIds = readWatermarkService.findReadUserIds(groupId, parseMsgIdLong(msgId), fromUserId);
        Set<String> readSet = new HashSet<>(readUserIds);

        List<Map<String, String>> readUsers = new ArrayList<>();
        List<Map<String, String>> unreadUsers = new ArrayList<>();
        for (ImGroupMember m : members) {
            if (m.getUserId() == null || m.getUserId().equals(fromUserId)) {
                continue; // 排除消息发送者自己
            }
            Map<String, String> entry = new HashMap<>();
            entry.put("userId", m.getUserId());
            ImUserDO user = userMap.get(m.getUserId());
            if (user != null) {
                entry.put("nickname", StringUtils.isNotBlank(user.getUserFullName()) ? user.getUserFullName()
                        : StringUtils.isNotBlank(user.getUserName()) ? user.getUserName() : m.getUserId());
                if (StringUtils.isNotBlank(user.getHeadImage())) {
                    entry.put("headImage", fileBaseUrl + "s/"
                            + java.util.Base64.getEncoder().encodeToString(user.getHeadImage().getBytes()));
                }
            } else {
                entry.put("nickname", m.getUserId());
            }
            if (readSet.contains(m.getUserId())) {
                readUsers.add(entry);
            } else {
                unreadUsers.add(entry);
            }
        }

        result.put("readCount", readUsers.size());
        result.put("unreadCount", unreadUsers.size());
        result.put("memberCount", memberCount);
        result.put("readUsers", readUsers);
        result.put("unreadUsers", unreadUsers);
        return result;
    }

    /**
     * 群已读增量查询：按 msgId 区间批量返回每条消息的最新 readCount（feat-group-read-count-refresh）。
     * 复用整群水位线批量计算（findByGroupId + countReadFromWatermarks），避免 N+1。
     *
     * @param chatId     群聊 chatId（100-2-groupId）
     * @param fromMsgId  区间下界（含）
     * @param toMsgId    区间上界（含）
     * @param userId     当前请求用户ID（成员校验）
     * @return {readCounts: [{msgId, readCount}], truncated: boolean}；非成员/区间非法时 readCounts 为空
     */
    public Map<String, Object> queryGroupReadCounts(String chatId, String fromMsgId, String toMsgId, String userId) {
        Map<String, Object> empty = new LinkedHashMap<>();
        empty.put("readCounts", Collections.emptyList());
        empty.put("truncated", false);

        if (chatId == null || !chatId.startsWith("100-2-") || fromMsgId == null || toMsgId == null) {
            return empty;
        }
        String groupId = chatId.substring("100-2-".length());

        // 与 queryGroupHistory 一致的成员校验：非群成员拒绝查看已读状态
        if (userId != null) {
            List<String> userGroupIds = groupMemberService.selectGroupIdsByUserId(userId);
            if (!userGroupIds.contains(groupId)) {
                log.warn("用户非群成员，拒绝查询群已读状态 - userId:{}, groupId:{}", userId, groupId);
                empty.put("error", "您不是该群成员，无权查询已读状态");
                return empty;
            }
        }

        long from = parseMsgIdLong(fromMsgId);
        long to = parseMsgIdLong(toMsgId);
        if (from > to) {
            return empty;
        }

        Map<String, Object> queryResult = imGroupMsgRecordService.queryGroupReadCountMessages(chatId, fromMsgId, toMsgId, 501);
        List<ImGroupMsgRecordMongo> messages = (List<ImGroupMsgRecordMongo>) queryResult.get("messages");
        boolean hasMore = Boolean.TRUE.equals(queryResult.get("hasMore"));

        List<ImGroupMemberReadWatermark> watermarks = readWatermarkService.findByGroupId(groupId);
        List<Map<String, Object>> readCounts = new ArrayList<>();
        if (messages != null) {
            for (ImGroupMsgRecordMongo msg : messages) {
                Map<String, Object> entry = new LinkedHashMap<>();
                entry.put("msgId", msg.getMsgId());
                // 排除发送者自己，口径与已读详情（getReadDetail）一致
                entry.put("readCount", readWatermarkService.countReadFromWatermarks(
                        watermarks, parseMsgIdLong(msg.getMsgId()), msg.getFromUserId()));
                readCounts.add(entry);
            }
        }

        Map<String, Object> result = new LinkedHashMap<>();
        result.put("readCounts", readCounts);
        result.put("truncated", hasMore);
        log.info("群已读增量查询完成 - chatId:{}, from:{}, to:{}, readCounts:{}",
                chatId, fromMsgId, toMsgId, readCounts);
        return result;
    }

    private long parseMsgIdLong(String msgId) {
        try {
            return Long.parseLong(msgId);
        } catch (Exception e) {
            return Long.MAX_VALUE;
        }
    }
}
