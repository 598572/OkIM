package com.xzll.business.service.impl;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper;
import com.xzll.business.config.nacos.AssistantAiConfig;
import com.xzll.business.entity.mysql.AssistantGroupConfig;
import com.xzll.business.entity.mysql.AssistantIndexGrant;
import com.xzll.business.entity.mysql.AssistantTask;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.AssistantGroupConfigMapper;
import com.xzll.business.mapper.AssistantIndexGrantMapper;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.service.AssistantGroupService;
import com.xzll.business.service.AssistantIndexService;
import com.xzll.business.service.AssistantTaskService;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.util.ChatIdUtils;
import com.xzll.common.util.msgId.SnowflakeIdService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.util.List;
import java.util.Map;

/**
 * 群助手服务实现（CH12-D，开发方案 §2/§7.2）。
 *
 * 边界纪律：
 * - 只认结构化提及命中机器人用户ID（at_user_ids），不以正文字符串 "@AI" 触发；
 * - 机器人自己的回复不再触发下一轮；
 * - 群公开回答只用群公开授权范围（启用时间之后），不使用任何个人面板上下文；
 * - 群回答发布由 {@link AssistantGroupAnswerPublisher} 走普通群消息链路；
 * - 非管理员启用被拒；停用后不受理新请求并撤销群公开授权。
 */
@Slf4j
@Service
public class AssistantGroupServiceImpl implements AssistantGroupService {

    @Resource
    private AssistantGroupConfigMapper configMapper;

    @Resource
    private AssistantIndexGrantMapper grantMapper;

    @Resource
    private AssistantIndexService indexService;

    @Resource
    private AssistantTaskService assistantTaskService;

    @Resource
    private ImGroupMemberMapper groupMemberMapper;

    @Resource
    private AssistantAiConfig aiConfig;

    @Resource
    private SnowflakeIdService snowflakeIdService;

    // ------------------------------------------------------------ 启用/停用

    @Override
    public WebBaseResponse<Object> enable(String userId, String groupId) {
        String permError = requireGroupManager(userId, groupId);
        if (permError != null) {
            return WebBaseResponse.returnResultError(permError);
        }
        String botUserId = aiConfig.getBotUserId();
        if (botUserId == null || botUserId.isBlank()) {
            return WebBaseResponse.returnResultError("机器人未配置，无法启用");
        }
        AssistantGroupConfig config = configMapper.selectOne(
                new LambdaQueryWrapper<AssistantGroupConfig>()
                        .eq(AssistantGroupConfig::getGroupId, groupId).last("LIMIT 1"));
        long now = System.currentTimeMillis();
        if (config == null) {
            config = new AssistantGroupConfig();
            config.setId(Long.parseLong(snowflakeIdService.generateSimpleMessageId()));
            config.setGroupId(groupId);
            config.setEnabled(1);
            config.setEnabledBy(userId);
            config.setBotUserId(botUserId);
            config.setEnabledAtMs(now);
            configMapper.insert(config);
        } else {
            config.setEnabled(1);
            config.setEnabledBy(userId);
            config.setBotUserId(botUserId);
            config.setEnabledAtMs(now);
            config.setDisabledAt(null);
            configMapper.updateById(config);
        }
        // 机器人以普通成员加入群（真实用户行；不可正常登录由部署侧保证）
        try {
            Long count = groupMemberMapper.selectCount(
                    new LambdaQueryWrapper<ImGroupMember>()
                            .eq(ImGroupMember::getGroupId, groupId)
                            .eq(ImGroupMember::getUserId, botUserId));
            if (count == null || count == 0) {
                ImGroupMember member = new ImGroupMember();
                member.setGroupId(groupId);
                member.setUserId(botUserId);
                member.setMemberRole(3);
                member.setJoinTime(now);
                groupMemberMapper.insert(member);
            }
        } catch (Exception e) {
            log.warn("机器人入群失败 groupId={}", groupId, e);
        }
        // 群公开索引授权：可见下界=本次启用时间（不自动公开启用前历史）
        ensureGroupGrant(groupId, botUserId, now);
        log.info("群助手已启用 group={} by={}", groupId, userId);
        return WebBaseResponse.returnResultSuccess(Map.of("groupId", groupId, "enabled", true));
    }

    @Override
    public WebBaseResponse<Object> disable(String userId, String groupId) {
        String permError = requireGroupManager(userId, groupId);
        if (permError != null) {
            return WebBaseResponse.returnResultError(permError);
        }
        configMapper.update(null, new LambdaUpdateWrapper<AssistantGroupConfig>()
                .eq(AssistantGroupConfig::getGroupId, groupId)
                .set(AssistantGroupConfig::getEnabled, 0)
                .set(AssistantGroupConfig::getDisabledAt, LocalDateTime.now()));
        // 停用后撤销群公开授权并安排删除该授权下的索引（停用不再受理新请求）
        AssistantIndexGrant grant = groupGrant(groupId);
        if (grant != null) {
            indexService.revokeGrant(grant.getId(), "群助手停用");
        }
        // 走查12项#9实锤：enable 时机器人以 memberRole=3 插入 im_group_member，
        // disable 却只撤授权不解除成员关系——成员列表/@候选里 AI 助手仍在，
        // 开关形同虚设。按开发方案「启用时才建立机器人成员关系」语义解除；
        // enable 侧已有幂等重插（count==0 才插），重开即恢复。
        try {
            String botUserId = aiConfig.getBotUserId();
            if (botUserId != null && !botUserId.isBlank()) {
                int removed = groupMemberMapper.delete(
                        new LambdaQueryWrapper<ImGroupMember>()
                                .eq(ImGroupMember::getGroupId, groupId)
                                .eq(ImGroupMember::getUserId, botUserId));
                log.info("群助手停用解除机器人成员 group={} bot={} removed={}", groupId, botUserId, removed);
            }
        } catch (Exception e) {
            // 解除失败不阻断停用主流程（受理/发布闸门已关，仅残留展示痕迹）
            log.warn("群助手停用解除机器人成员失败 group={}", groupId, e);
        }
        log.info("群助手已停用 group={} by={}", groupId, userId);
        return WebBaseResponse.returnResultSuccess(Map.of("groupId", groupId, "enabled", false));
    }

    @Override
    public WebBaseResponse<Object> status(String groupId) {
        AssistantGroupConfig config = configMapper.selectOne(
                new LambdaQueryWrapper<AssistantGroupConfig>()
                        .eq(AssistantGroupConfig::getGroupId, groupId).last("LIMIT 1"));
        return WebBaseResponse.returnResultSuccess(Map.of(
                "groupId", groupId,
                "enabled", config != null && config.getEnabled() != null && config.getEnabled() == 1,
                "enabledAtMs", config == null || config.getEnabledAtMs() == null
                        ? 0 : config.getEnabledAtMs()));
    }

    // ------------------------------------------------------------ 提及触发

    @Override
    public void handleGroupMention(String chatId, String groupId, String senderUserId,
                                   String msgContent, String msgId, List<String> atUserIds) {
        try {
            String botUserId = aiConfig.getBotUserId();
            if (botUserId == null || botUserId.isBlank()) {
                return;
            }
            if (botUserId.equals(senderUserId)) {
                return; // 机器人自己的回复不触发下一轮
            }
            // 只认结构化提及命中机器人用户ID；纯文本 "@AI" 不触发
            if (atUserIds == null || !atUserIds.contains(botUserId)) {
                return;
            }
            AssistantGroupConfig config = configMapper.selectOne(
                    new LambdaQueryWrapper<AssistantGroupConfig>()
                            .eq(AssistantGroupConfig::getGroupId, groupId).last("LIMIT 1"));
            if (config == null || config.getEnabled() == null || config.getEnabled() != 1) {
                return; // 未启用：不受理
            }
            assistantTaskService.createGroupMentionTask(
                    groupId, chatId, botUserId, senderUserId, msgContent, msgId,
                    config.getEnabledAtMs());
        } catch (Exception e) {
            log.warn("群提及触发处理失败（不阻断消息主链路） msgId={}", msgId, e);
        }
    }

    // ------------------------------------------------------------ 工具

    private void ensureGroupGrant(String groupId, String botUserId, long enabledAtMs) {
        AssistantIndexGrant existing = groupGrant(groupId);
        if (existing != null) {
            existing.setStatus(AssistantIndexGrant.STATUS_ACTIVE);
            existing.setVisibleFromMs(enabledAtMs);
            grantMapper.updateById(existing);
            return;
        }
        AssistantIndexGrant grant = new AssistantIndexGrant();
        grant.setId(Long.parseLong(snowflakeIdService.generateSimpleMessageId()));
        grant.setGrantType(AssistantIndexGrant.TYPE_GROUP_PUBLIC);
        grant.setUserId(botUserId);
        grant.setChatId(ChatIdUtils.buildGroupChatId(ImConstant.DEFAULT_BIZ_TYPE,
                Long.parseLong(groupId)));
        grant.setChatType(AssistantTask.CHAT_TYPE_GROUP);
        grant.setStatus(AssistantIndexGrant.STATUS_ACTIVE);
        grant.setVisibleFromMs(enabledAtMs);
        grant.setWatermarkTimeMs(0L);
        grantMapper.insert(grant);
    }

    private AssistantIndexGrant groupGrant(String groupId) {
        String chatId = ChatIdUtils.buildGroupChatId(ImConstant.DEFAULT_BIZ_TYPE,
                Long.parseLong(groupId));
        return grantMapper.selectOne(new LambdaQueryWrapper<AssistantIndexGrant>()
                .eq(AssistantIndexGrant::getGrantType, AssistantIndexGrant.TYPE_GROUP_PUBLIC)
                .eq(AssistantIndexGrant::getChatId, chatId)
                .last("LIMIT 1"));
    }

    /** 仅群主/管理员可操作（memberRole 1-群主 2-管理员）；非管理员启用被拒 */
    private String requireGroupManager(String userId, String groupId) {
        try {
            List<ImGroupMember> members = groupMemberMapper.selectList(
                    new LambdaQueryWrapper<ImGroupMember>()
                            .eq(ImGroupMember::getGroupId, groupId)
                            .eq(ImGroupMember::getUserId, userId)
                            .last("LIMIT 1"));
            if (members.isEmpty()) {
                return "你不是该群成员";
            }
            Integer role = members.get(0).getMemberRole();
            if (role == null || (role != 1 && role != 2)) {
                return "仅群主或管理员可以操作群助手";
            }
            return null;
        } catch (Exception e) {
            log.warn("群角色校验失败 groupId={}", groupId, e);
            return "权限校验失败，请稍后重试";
        }
    }
}
