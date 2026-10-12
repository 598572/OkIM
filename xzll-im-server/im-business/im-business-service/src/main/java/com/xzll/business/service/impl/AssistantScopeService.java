package com.xzll.business.service.impl;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.xzll.business.entity.mysql.AssistantIndexGrant;
import com.xzll.business.mapper.AssistantIndexGrantMapper;
import com.xzll.business.service.AssistantIndexService;
import com.xzll.business.service.GroupMemberService;
import com.xzll.common.util.ChatIdUtils;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Optional;
import java.util.Set;

/**
 * M3 跨会话授权聚合（scope=ALL，作者拍板"通用助手一步到位"）。
 *
 * 单一真相：dispatch（聚合 grantIds 给 Python 向量检索）与 AssistantMessageReader
 * （回源集合过滤/内存复核）共用本服务；每次调用现算、不持久化聚合快照——
 * 撤销授权/退群即刻失效，授权模型无窗口期。
 *
 * 范围语义（比"我全部会话"更保守、更合规）：
 * - 个人授权：PERSONAL ACTIVE 且属于当前用户——即在会话里用过助手的会话，
 *   visibleFromMs 天然携带个人清空水位；
 * - 群公开授权：GROUP_PUBLIC ACTIVE 且当前用户仍是该群成员（现查成员资格）。
 */
@Slf4j
@Component
public class AssistantScopeService {

    @Resource
    private AssistantIndexGrantMapper grantMapper;

    @Resource
    private GroupMemberService groupMemberService;

    @Resource
    private AssistantIndexService indexService;

    @Resource
    private org.springframework.data.mongodb.core.MongoTemplate mongoTemplate;

    /** 一条可跨会话检索的会话：grantId 供向量过滤；chatId/visibleFromMs 供回源边界。 */
    public record AuthorizedChat(String grantId, String chatId, String chatType, long visibleFromMs) {
    }

    /** 解析当前用户可跨会话检索的授权集合（现算）。 */
    public List<AuthorizedChat> authorizedChats(String userId) {
        if (userId == null || userId.isBlank()) {
            return List.of();
        }
        List<AssistantIndexGrant> grants = grantMapper.selectList(
                new LambdaQueryWrapper<AssistantIndexGrant>()
                        .eq(AssistantIndexGrant::getStatus, AssistantIndexGrant.STATUS_ACTIVE)
                        .and(w -> w.eq(AssistantIndexGrant::getGrantType, AssistantIndexGrant.TYPE_PERSONAL)
                                .eq(AssistantIndexGrant::getUserId, userId)
                                .or(w2 -> w2.eq(AssistantIndexGrant::getGrantType,
                                        AssistantIndexGrant.TYPE_GROUP_PUBLIC))));
        if (grants.isEmpty()) {
            return List.of();
        }
        Set<String> myGroups = new HashSet<>(Optional.ofNullable(
                groupMemberService.selectGroupIdsByUserId(userId)).orElse(List.of()));
        LinkedHashMap<String, AuthorizedChat> out = new LinkedHashMap<>();
        for (AssistantIndexGrant g : grants) {
            String chatId = g.getChatId();
            // 纵深：状态/会话键不合法的行一律跳过（正常由查询条件保证，此处兜底）
            if (chatId == null || chatId.isBlank()
                    || !AssistantIndexGrant.STATUS_ACTIVE.equals(g.getStatus())) {
                continue;
            }
            boolean allowed;
            if (ChatIdUtils.isGroupChat(chatId)) {
                // P1 修复（独立复核 2026-10-07）：**所有**群会话授权（含 PERSONAL）
                // 都必须受当前成员资格约束——用户在群内用过个人助手产生 PERSONAL
                // ACTIVE grant 后退群/被移出，成员软删不撤销 grant，若不校验，
                // scope=ALL 会继续取回退群前的群原文（独立反例已复现）。
                String groupId = ChatIdUtils.extractGroupIdFromChatId(chatId);
                allowed = groupId != null && myGroups.contains(groupId);
            } else {
                // 单聊：chatId 段含双方 userId，构建即约束参与者；
                // PERSONAL 授权本身就是"本人在该会话用过助手"的凭据
                allowed = AssistantIndexGrant.TYPE_PERSONAL.equals(g.getGrantType())
                        && userId.equals(g.getUserId());
            }
            if (!allowed) {
                continue;
            }
            String chatType = g.getChatType() == null || g.getChatType().isBlank()
                    ? (ChatIdUtils.isGroupChat(chatId) ? "GROUP" : "C2C")
                    : g.getChatType();
            out.putIfAbsent(chatId, new AuthorizedChat(g.getId().toString(), chatId, chatType,
                    g.getVisibleFromMs() == null ? 0L : g.getVisibleFromMs()));
        }
        return List.copyOf(out.values());
    }

    /** 授权集合对应的 grantId 列表（向量检索过滤用）。 */
    public List<String> authorizedGrantIds(String userId) {
        return authorizedChats(userId).stream().map(AuthorizedChat::grantId).toList();
    }

    /**
     * M3 契约收口（独立复核"ALL≠全部当前会话"）：scope=ALL 的授权集合 =
     * **本人当前全部可见会话**——在已有 ACTIVE 授权基础上，为尚未用过助手的
     * 会话自动建立个人授权（群会话要求当前成员资格；授权建立即触发异步
     * BACKFILL 回填，索引渐近补齐）。全部现算：退群/删会话即刻失效。
     */
    public List<AuthorizedChat> currentAuthorizedChats(String userId) {
        LinkedHashMap<String, AuthorizedChat> out = new LinkedHashMap<>();
        for (AuthorizedChat c : authorizedChats(userId)) {
            out.putIfAbsent(c.chatId(), c);
        }
        if (userId == null || userId.isBlank()) {
            return List.copyOf(out.values());
        }
        // 补齐群会话（当前成员资格为准）
        for (String groupId : Optional.ofNullable(
                groupMemberService.selectGroupIdsByUserId(userId)).orElse(List.of())) {
            String chatId = ChatIdUtils.buildGroupChatId(null, Long.parseLong(groupId));
            if (out.containsKey(chatId)) {
                continue;
            }
            var grant = indexService.ensurePersonalGrant(userId, chatId, "GROUP");
            out.put(chatId, new AuthorizedChat(grant.getId().toString(), chatId, "GROUP",
                    grant.getVisibleFromMs() == null ? 0L : grant.getVisibleFromMs()));
        }
        // 补齐单聊会话（Mongo C2C 消息记录的 chatId 去重，chatId 段含本人）
        for (String chatId : fetchC2CChatIds(userId)) {
            if (chatId == null || chatId.isBlank() || out.containsKey(chatId)) {
                continue;
            }
            var grant = indexService.ensurePersonalGrant(userId, chatId, "C2C");
            out.put(chatId, new AuthorizedChat(grant.getId().toString(), chatId, "C2C",
                    grant.getVisibleFromMs() == null ? 0L : grant.getVisibleFromMs()));
        }
        return List.copyOf(out.values());
    }

    /** 单聊会话枚举（C2C 消息按本人收发去重 chatId）；protected 供测试覆写。 */
    protected List<String> fetchC2CChatIds(String userId) {
        try {
            var distinct = mongoTemplate.getCollection("im_c2c_msg_record").distinct(
                    "chatId",
                    com.mongodb.client.model.Filters.or(
                            com.mongodb.client.model.Filters.eq("fromUserId", userId),
                            com.mongodb.client.model.Filters.eq("toUserId", userId)),
                    String.class);
            List<String> out = new ArrayList<>();
            for (String chatId : distinct) {
                if (chatId != null && !chatId.isBlank() && chatId.startsWith("100-1-")) {
                    out.add(chatId);
                }
            }
            return out;
        } catch (Exception e) {
            log.warn("枚举单聊会话失败 user={}", userId, e);
            return List.of();
        }
    }
}
