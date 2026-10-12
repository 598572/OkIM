package com.xzll.business.service.impl;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.xzll.business.entity.mysql.ImFriendRelation;
import com.xzll.business.entity.mysql.ImGroup;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImFriendRelationMapper;
import com.xzll.business.mapper.ImGroupMapper;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.service.GroupMemberService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;

/**
 * 助手个人数据只读查询（作者反馈"权限大一些、能做的事多一些"——第一步：社交概览）。
 *
 * 纪律：仅本人数据；userId 一律取自任务归属（AssistantInternalController 从任务
 * 恢复），模型参数/HTTP 请求体不可指定他人——与消息读取器同一信任边界。
 * 只读聚合，不写任何业务数据（写操作类能力另行提案）。
 */
@Slf4j
@Service
public class AssistantProfileService {

    @Resource
    private ImFriendRelationMapper friendRelationMapper;

    @Resource
    private GroupMemberService groupMemberService;

    @Resource
    private ImGroupMapper groupMapper;

    @Resource
    private ImGroupMemberMapper groupMemberMapper;

    @Resource
    private org.springframework.data.mongodb.core.MongoTemplate mongoTemplate;

    @Resource
    private com.xzll.business.mapper.AssistantSocialPostReadonlyMapper socialPostMapper;

    @Resource
    private com.xzll.business.mapper.ImUserMapper imUserMapper;

    /** 本人社交概览：好友数 + 所在群（群名/成员数）。 */
    public Map<String, Object> myStats(String userId) {
        // 好友数：双向关系且未删除（拉黑仍是好友，计入）
        Long friendCount = friendRelationMapper.selectCount(
                new LambdaQueryWrapper<ImFriendRelation>()
                        .eq(ImFriendRelation::getDelFlag, false)
                        .and(w -> w.eq(ImFriendRelation::getUserId, userId)
                                .or().eq(ImFriendRelation::getFriendId, userId)));

        // 我的群：成员资格现查（复用成员服务缓存）→ 正常群 → 群名 + 在群成员数
        List<String> groupIds = Optional.ofNullable(
                groupMemberService.selectGroupIdsByUserId(userId)).orElse(List.of());
        List<Map<String, Object>> groups = new ArrayList<>();
        for (String groupId : groupIds) {
            ImGroup group = groupMapper.selectOne(new LambdaQueryWrapper<ImGroup>()
                    .eq(ImGroup::getGroupId, groupId)
                    .eq(ImGroup::getStatus, 1)
                    .last("LIMIT 1"));
            if (group == null) {
                continue; // 群已解散：不计入
            }
            Long memberCount = groupMemberMapper.selectCount(
                    new LambdaQueryWrapper<ImGroupMember>()
                            .eq(ImGroupMember::getGroupId, groupId)
                            .eq(ImGroupMember::getStatus, 1));
            groups.add(Map.of(
                    "groupId", groupId,
                    "groupName", group.getGroupName() == null ? "" : group.getGroupName(),
                    "memberCount", memberCount));
        }
        log.info("助手个人概览查询 user={} friendCount={} groupCount={}", userId, friendCount, groups.size());
        return Map.of(
                "friendCount", friendCount == null ? 0L : friendCount,
                "groupCount", groups.size(),
                "groups", groups);
    }

    /** 最近私聊对象数上限（工具用；防全量扫描） */
    private static final int RECENT_CONTACTS_LIMIT = 8;
    /** 聚合扫描的消息条数上限（对端去重前） */
    private static final int RECENT_SCAN_LIMIT = 300;

    /**
     * 最近联系人（round-5 能力扩展，只读、仅本人）：按 C2C 消息时间倒序取
     * 与"我"私聊过的对端用户（含昵称），不区分我发/我收。聚合走 Mongo
     * （C2C 消息在 Mongo）；昵称批量查 MySQL（userFullName 优先）。
     */
    public List<Map<String, Object>> recentContacts(String userId) {
        // 聚合：我的消息（from=me or to=me）按时间倒序，取对端 uid 去重
        var match = org.springframework.data.mongodb.core.aggregation.Aggregation.match(
                new org.springframework.data.mongodb.core.query.Criteria().orOperator(
                        org.springframework.data.mongodb.core.query.Criteria.where("fromUserId").is(userId),
                        org.springframework.data.mongodb.core.query.Criteria.where("toUserId").is(userId)));
        var agg = org.springframework.data.mongodb.core.aggregation.Aggregation.newAggregation(
                match,
                org.springframework.data.mongodb.core.aggregation.Aggregation.sort(
                        org.springframework.data.domain.Sort.Direction.DESC, "msgCreateTime"),
                org.springframework.data.mongodb.core.aggregation.Aggregation.limit(RECENT_SCAN_LIMIT));
        var results = mongoTemplate.aggregate(agg, "im_c2c_msg_record", org.bson.Document.class);
        LinkedHashMap<String, Long> peers = new LinkedHashMap<>();
        for (org.bson.Document doc : results.getMappedResults()) {
            String from = doc.getString("fromUserId");
            String to = doc.getString("toUserId");
            String peer = userId.equals(from) ? to : from;
            if (peer == null || peer.isBlank() || peer.equals(userId) || peers.containsKey(peer)) {
                continue;
            }
            peers.put(peer, Optional.ofNullable(doc.getLong("msgCreateTime")).orElse(0L));
            if (peers.size() >= RECENT_CONTACTS_LIMIT) {
                break;
            }
        }
        // 批量解析昵称（业务键 userId 查询，ImUserDO 主键是自增 id——不能 selectBatchIds）
        Map<String, com.xzll.common.pojo.entity.ImUserDO> users = peers.isEmpty()
                ? Map.of()
                : imUserMapper.selectList(
                        new LambdaQueryWrapper<com.xzll.common.pojo.entity.ImUserDO>()
                                .in(com.xzll.common.pojo.entity.ImUserDO::getUserId, peers.keySet()))
                        .stream()
                        .collect(java.util.stream.Collectors.toMap(
                                com.xzll.common.pojo.entity.ImUserDO::getUserId, u -> u, (a, b) -> a));
        List<Map<String, Object>> out = new ArrayList<>();
        for (Map.Entry<String, Long> e : peers.entrySet()) {
            com.xzll.common.pojo.entity.ImUserDO u = users.get(e.getKey());
            String name = u == null ? e.getKey()
                    : (isBlank(u.getUserFullName()) ? isBlank(u.getUserName()) ? e.getKey() : u.getUserName()
                            : u.getUserFullName());
            out.add(Map.of("userId", e.getKey(), "name", name, "lastTimeMs", e.getValue()));
        }
        log.info("助手最近联系人查询 user={} count={}", userId, out.size());
        return out;
    }

    private static boolean isBlank(String s) {
        return s == null || s.isBlank();
    }

    /** 朋友圈帖子数上限（工具用） */
    private static final int RECENT_MOMENTS_LIMIT = 10;

    /**
     * 我的朋友圈帖子（round-7 能力扩展，只读、仅本人）：本人发布的正常状态帖子，
     * 按创建时间倒序。媒体只回传数量不回传 URL（工具场景不需要图片加载）。
     */
    public List<Map<String, Object>> recentMoments(String userId) {
        var rows = socialPostMapper.selectList(
                new LambdaQueryWrapper<com.xzll.business.entity.mysql.AssistantSocialPostReadonly>()
                        .eq(com.xzll.business.entity.mysql.AssistantSocialPostReadonly::getUserId,
                                Long.parseLong(userId))
                        .eq(com.xzll.business.entity.mysql.AssistantSocialPostReadonly::getStatus, 1)
                        .orderByDesc(com.xzll.business.entity.mysql.AssistantSocialPostReadonly::getId)
                        .last("LIMIT " + RECENT_MOMENTS_LIMIT));
        List<Map<String, Object>> out = new ArrayList<>();
        for (var post : rows) {
            int mediaCount = 0;
            String media = post.getMediaUrls();
            if (media != null && media.startsWith("[")) {
                try {
                    mediaCount = com.fasterxml.jackson.databind.node.ArrayNode.class.cast(
                            new com.fasterxml.jackson.databind.ObjectMapper().readTree(media)).size();
                } catch (Exception ignored) {
                    mediaCount = 0;
                }
            }
            out.add(Map.of(
                    "postId", String.valueOf(post.getId()),
                    "content", post.getContent() == null ? "" : post.getContent(),
                    "likeCount", post.getLikeCount() == null ? 0 : post.getLikeCount(),
                    "commentCount", post.getCommentCount() == null ? 0 : post.getCommentCount(),
                    "mediaCount", mediaCount,
                    "createdAtMs", post.getCreatedAt() == null ? 0L
                            : post.getCreatedAt().atZone(java.time.ZoneId.of("Asia/Shanghai"))
                            .toInstant().toEpochMilli()));
        }
        log.info("助手朋友圈查询 user={} count={}", userId, out.size());
        return out;
    }
}
