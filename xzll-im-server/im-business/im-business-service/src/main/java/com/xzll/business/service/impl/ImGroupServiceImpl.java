package com.xzll.business.service.impl;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.xzll.business.entity.mysql.ImGroup;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupMapper;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.business.service.GroupMemberService;
import com.xzll.business.service.ImGroupService;
import com.xzll.business.service.UserGroupCacheService;
import com.xzll.common.pojo.dto.GroupDTO;
import com.xzll.common.pojo.dto.GroupMemberDTO;
import com.xzll.common.pojo.entity.ImUserDO;
import com.xzll.common.pojo.request.AddGroupMemberAO;
import com.xzll.common.pojo.request.CreateGroupAO;
import com.xzll.common.pojo.request.GroupSendMsgAO;
import com.xzll.common.pojo.request.RemoveGroupMemberAO;
import com.xzll.common.pojo.request.TransferOwnerAO;
import com.xzll.common.pojo.request.UpdateGroupAO;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.common.rocketmq.UserGroupCacheUpdatedEvent;
import com.xzll.common.util.ChatIdUtils;
import com.xzll.common.util.msgId.SnowflakeIdService;
import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import cn.hutool.json.JSONUtil;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.BeanUtils;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;

/**
 * @Author: hzz
 * @Date: 2026-02-05
 * @Description: 群组服务实现类
 */
@Slf4j
@Service
public class ImGroupServiceImpl implements ImGroupService {

    @Resource
    private ImGroupMapper imGroupMapper;

    @Resource
    private ImGroupMemberMapper imGroupMemberMapper;

    @Resource
    private GroupMemberService groupMemberService;

    @Resource
    private SnowflakeIdService snowflakeIdService;

    @Resource
    private UserGroupCacheService userGroupCacheService;

    @Resource
    private com.xzll.business.service.GroupMembersCacheService groupMembersCacheService;

    @Resource
    private com.xzll.business.service.ImGroupMsgReadWatermarkService imGroupMsgReadWatermarkService;

    @Resource
    private com.xzll.business.service.GroupInfoCacheService groupInfoCacheService;

    @Resource
    private com.xzll.business.service.GroupSystemMsgService groupSystemMsgService;

    @Resource
    private ImUserMapper imUserMapper;

    @Resource
    private RocketMqProducerWrap rocketMqProducerWrap;

    @Value("${minio.file.upload.base-url:http://localhost:8080/im-business/api/file/}")
    private String fileBaseUrl;

    @Override
    @Transactional(rollbackFor = Exception.class)
    public String createGroup(CreateGroupAO request) {
        log.info("[创建群组] 开始创建群组 - groupName:{}, ownerId:{}",
                request.getGroupName(), request.getOwnerId());

        // 1. 生成群组ID（使用雪花算法生成消息ID作为群ID）
        String groupId = snowflakeIdService.generateSimpleMessageId();

        // 2. 创建群组实体
        ImGroup imGroup = new ImGroup();
        imGroup.setGroupId(groupId);
        imGroup.setGroupName(request.getGroupName());
        imGroup.setGroupAvatar(request.getGroupAvatar());
        imGroup.setGroupDesc(request.getGroupDesc());
        imGroup.setOwnerId(request.getOwnerId());
        imGroup.setMaxMemberCount(request.getMaxMemberCount() != null ? request.getMaxMemberCount() : 500);
        int initialMemberCount = (request.getMemberIds() != null ? request.getMemberIds().size() : 0) + 1; // +1 群主
        imGroup.setCurrentCount(initialMemberCount);
        imGroup.setGroupType(request.getGroupType() != null ? request.getGroupType() : 1);
        imGroup.setStatus(1); // 正常状态
        imGroup.setCreateTime(new java.util.Date());
        imGroup.setUpdateTime(new java.util.Date());

        // 3. 保存群组信息
        imGroupMapper.insert(imGroup);

        log.info("[创建群组] 群组信息保存成功 - groupId:{}", groupId);

        // 4. 添加群成员（调用GroupMemberService，包含群主）
        try {
            int memberCount = groupMemberService.batchAddGroupMembers(
                    groupId,
                    request.getMemberIds() != null ? request.getMemberIds() : new java.util.ArrayList<>(),
                    request.getOwnerId()
            );

            log.info("[创建群组] 批量添加群成员成功 - groupId:{}, count:{}", groupId, memberCount);

            // 更新群组的当前成员数
            imGroup.setCurrentCount(memberCount);
            imGroup.setUpdateTime(new java.util.Date());
            imGroupMapper.updateById(imGroup);

        } catch (Exception e) {
            log.error("[创建群组] 批量添加群成员失败 - groupId:{}", groupId, e);
            throw new RuntimeException("批量添加群成员失败，群组创建回滚", e);
        }

        // 5. 更新缓存：所有群成员（包括群主）加入群
        try {
            // 确保memberIds包含所有成员（包括群主），用于缓存更新
            List<String> allMemberIds = new java.util.ArrayList<>();
            if (request.getMemberIds() != null) {
                allMemberIds.addAll(request.getMemberIds());
            }
            // 添加群主到成员列表（如果不在其中）
            if (!allMemberIds.contains(request.getOwnerId())) {
                allMemberIds.add(request.getOwnerId());
            }
            userGroupCacheService.onBatchUserJoinGroup(allMemberIds, groupId);
            log.info("[创建群组] 更新所有成员缓存成功 - groupId:{}, memberCount:{}", groupId, allMemberIds.size());

            // 写入群成员角色缓存（群主→1，其余→3），供撤回/禁言等角色校验读取
            java.util.Map<String, Integer> roleMap = new java.util.HashMap<>();
            for (String mid : allMemberIds) {
                roleMap.put(mid, mid.equals(request.getOwnerId()) ? 1 : 3);
            }
            groupMembersCacheService.upsertMembers(groupId, roleMap);
            // 新群默认未全员禁言，warm group:info 缓存
            groupInfoCacheService.upsertAllMuted(groupId, 0);
        } catch (Exception e) {
            log.error("[创建群组] 更新缓存失败 - groupId:{}, memberIds:{}", groupId, request.getMemberIds(), e);
        }

        // 6. 发送建群系统消息，通知所有群成员
        try {
            String chatId = ChatIdUtils.buildGroupChatId(ImConstant.DEFAULT_BIZ_TYPE, Long.parseLong(groupId));
            String msgId = snowflakeIdService.generateSimpleMessageId();

            GroupSendMsgAO groupMsg = new GroupSendMsgAO();
            groupMsg.setMsgId(msgId);
            groupMsg.setClientMsgId(msgId);
            groupMsg.setGroupId(groupId);
            groupMsg.setGroupName(request.getGroupName());
            groupMsg.setFromUserId(request.getOwnerId());
            groupMsg.setFromNickname("");
            groupMsg.setFromAvatar("");
            groupMsg.setMsgFormat(9); // 系统消息
            groupMsg.setMsgContent("群聊已创建");
            groupMsg.setMemberCount(initialMemberCount);
            groupMsg.setMsgCreateTime(System.currentTimeMillis());
            groupMsg.setChatId(chatId);

            ClusterEvent clusterEvent = new ClusterEvent();
            clusterEvent.setClusterEventType(ImConstant.ClusterEventTypeConstant.GROUP_SEND_MSG);
            clusterEvent.setData(JSONUtil.toJsonStr(groupMsg));

            boolean sendResult = rocketMqProducerWrap.sendClusterEvent(
                    ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC, clusterEvent, chatId);
            log.info("[创建群组] 发送建群通知消息{} - groupId:{}, chatId:{}",
                    sendResult ? "成功" : "失败", groupId, chatId);
        } catch (Exception e) {
            log.error("[创建群组] 发送建群通知消息异常（不影响建群结果） - groupId:{}", groupId, e);
        }

        log.info("[创建群组] 群组创建完成 - groupId:{}", groupId);
        return groupId;
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public int addGroupMembers(AddGroupMemberAO request) {
        log.info("[添加群成员] 开始添加群成员 - groupId:{}, memberCount:{}",
                request.getGroupId(), request.getMemberIds().size());

        // 1. 查询群组信息并验证状态
        ImGroup imGroup = imGroupMapper.selectOne(
                new LambdaQueryWrapper<ImGroup>()
                        .eq(ImGroup::getGroupId, request.getGroupId())
        );

        if (imGroup == null) {
            log.warn("[添加群成员] 群组不存在 - groupId:{}", request.getGroupId());
            throw new RuntimeException("群组不存在");
        }

        // 2. 验证操作人权限（群主或管理员才能加人）
        String operatorId = request.getOperatorId();
        if (operatorId != null && !operatorId.isEmpty()) {
            ImGroupMember operatorMember = imGroupMemberMapper.selectOne(
                    new LambdaQueryWrapper<ImGroupMember>()
                            .eq(ImGroupMember::getGroupId, request.getGroupId())
                            .eq(ImGroupMember::getUserId, operatorId)
                            .eq(ImGroupMember::getStatus, 1)
            );
            if (operatorMember == null || operatorMember.getMemberRole() > 2) {
                log.warn("[添加群成员] 操作人不是群主或管理员，无权添加成员 - groupId:{}, operatorId:{}",
                        request.getGroupId(), operatorId);
                throw new RuntimeException("无权添加群成员");
            }
        }

        // 3. 验证群组状态（只有正常状态才能加人）
        if (imGroup.getStatus() != 1) {
            log.warn("[添加群成员] 群组状态异常，无法添加成员 - groupId:{}, status:{}",
                    request.getGroupId(), imGroup.getStatus());
            throw new RuntimeException("群组状态异常，无法添加成员");
        }

        // 3. 验证成员数量限制
        if (imGroup.getMaxMemberCount() != null && imGroup.getCurrentCount() != null) {
            int currentCount = imGroup.getCurrentCount();
            int maxCount = imGroup.getMaxMemberCount();
            int addCount = request.getMemberIds().size();

            if (currentCount + addCount > maxCount) {
                log.warn("[添加群成员] 群成员数量已达上限 - groupId:{}, current:{}, max:{}, add:{}",
                        request.getGroupId(), currentCount, maxCount, addCount);
                throw new RuntimeException("群成员数量已达上限");
            }
        }

        int successCount = 0;
        long joinTime = System.currentTimeMillis();
        java.time.LocalDateTime now = java.time.LocalDateTime.now();
        Integer joinType = request.getJoinType() != null ? request.getJoinType() : 2;

        // 4. 检查哪些成员已有记录（含软删 status=0：唯一键 uk_group_user 不区分 status，
        //    被移除/退出过的成员重新添加时直接 INSERT 会撞唯一键报 DuplicateKeyException）
        List<ImGroupMember> existingRows = imGroupMemberMapper.selectList(
                new LambdaQueryWrapper<ImGroupMember>()
                        .eq(ImGroupMember::getGroupId, request.getGroupId())
                        .in(ImGroupMember::getUserId, request.getMemberIds())
        );
        java.util.Set<String> activeIds = existingRows.stream()
                .filter(m -> m.getStatus() != null && m.getStatus() == 1)
                .map(ImGroupMember::getUserId)
                .collect(java.util.stream.Collectors.toSet());
        java.util.Map<String, ImGroupMember> inactiveRows = existingRows.stream()
                .filter(m -> m.getStatus() == null || m.getStatus() != 1)
                .collect(java.util.stream.Collectors.toMap(
                        ImGroupMember::getUserId, m -> m, (a, b) -> a));

        if (!activeIds.isEmpty()) {
            log.warn("[添加群成员] 部分成员已在群中，将被跳过 - groupId:{}, existingMembers:{}",
                    request.getGroupId(), activeIds);
        }

        // 5. 复活软删成员（status=0 → 1），再过滤出真正的新成员
        for (ImGroupMember row : inactiveRows.values()) {
            row.setStatus(1);
            row.setMemberRole(3);
            row.setJoinTime(joinTime);
            row.setJoinType(joinType);
            row.setUpdateTime(now);
            imGroupMemberMapper.updateById(row);
            successCount++;
            log.info("[添加群成员] 复活软删成员 - groupId:{}, userId:{}",
                    request.getGroupId(), row.getUserId());
        }

        List<String> newMemberIds = request.getMemberIds().stream()
                .filter(memberId -> !activeIds.contains(memberId) && !inactiveRows.containsKey(memberId))
                .collect(java.util.stream.Collectors.toList());

        if (newMemberIds.isEmpty()) {
            log.warn("[添加群成员] 无新成员需插入，已复活/跳过既有记录 - groupId:{}, 复活:{}, 跳过:{}",
                    request.getGroupId(), inactiveRows.size(), activeIds.size());
            if (successCount > 0) {
                imGroupMapper.incrementCurrentCount(request.getGroupId(), successCount);
                log.info("[添加群成员] 更新群成员数成功 - groupId:{}, added:{}",
                        request.getGroupId(), successCount);
                // 复活成员同样需要刷新用户群缓存与角色缓存（否则 im-connect 权限校验不认）
                try {
                    List<String> revivedIds = new java.util.ArrayList<>(inactiveRows.keySet());
                    userGroupCacheService.onBatchUserJoinGroup(revivedIds, request.getGroupId());
                    java.util.Map<String, Integer> roleMap = new java.util.HashMap<>();
                    for (String mid : revivedIds) {
                        roleMap.put(mid, 3);
                    }
                    groupMembersCacheService.upsertMembers(request.getGroupId(), roleMap);
                } catch (Exception e) {
                    log.error("[添加群成员] 更新缓存失败 - groupId:{}", request.getGroupId(), e);
                }
                // 通知 im-connect 更新群分片（复活成员已在线时，仅写 Redis 不会补分片，
                // 群消息广播会漏推——复测实锤：退群再拉回后收不到实时消息）
                for (String revivedId : inactiveRows.keySet()) {
                    sendUserGroupCacheUpdatedEvent(
                            revivedId, List.of(request.getGroupId()), "GROUP_MEMBER_REVIVE");
                }
                groupSystemMsgService.sendSystemMessage(
                        request.getGroupId(), nicknamesOf(inactiveRows.keySet()) + " 进群");
            }
            return successCount;
        }

        // 6. 构建所有新成员的实体列表
        List<ImGroupMember> memberList = new java.util.ArrayList<>(newMemberIds.size());

        for (String memberId : newMemberIds) {
            ImGroupMember groupMember = new ImGroupMember();
            groupMember.setGroupId(request.getGroupId());
            groupMember.setUserId(memberId);
            groupMember.setMemberRole(3); // 默认为普通成员
            groupMember.setJoinTime(joinTime);
            groupMember.setJoinType(joinType);
            groupMember.setStatus(1); // 正常状态
            groupMember.setCreateTime(now);
            groupMember.setUpdateTime(now);
            memberList.add(groupMember);
        }

        // 7. 批量插入所有新成员
        try {
            imGroupMemberMapper.batchInsert(memberList);
            successCount = memberList.size();
            log.info("[添加群成员] 批量添加成员成功 - groupId:{}, count:{}", request.getGroupId(), successCount);
        } catch (Exception e) {
            log.error("[添加群成员] 批量添加成员失败 - groupId:{}", request.getGroupId(), e);
            throw new RuntimeException("批量添加成员失败", e);
        }

        // 更新群组的当前成员数（原子操作）
        if (successCount > 0) {
            try {
                imGroupMapper.incrementCurrentCount(request.getGroupId(), successCount);
                log.info("[添加群成员] 更新群成员数成功 - groupId:{}, added:{}",
                        request.getGroupId(), successCount);
            } catch (Exception e) {
                log.error("[添加群成员] 更新群成员数失败 - groupId:{}", request.getGroupId(), e);
                throw new RuntimeException("更新群成员数失败", e);
            }

            // 8. 更新缓存：新成员加入群
            try {
                userGroupCacheService.onBatchUserJoinGroup(newMemberIds, request.getGroupId());
                log.info("[添加群成员] 更新缓存成功 - groupId:{}, count:{}", request.getGroupId(), newMemberIds.size());

                // 写入新成员角色缓存（默认普通成员）
                java.util.Map<String, Integer> roleMap = new java.util.HashMap<>();
                for (String mid : newMemberIds) {
                    roleMap.put(mid, 3);
                }
                groupMembersCacheService.upsertMembers(request.getGroupId(), roleMap);
            } catch (Exception e) {
                log.error("[添加群成员] 更新缓存失败 - groupId:{}", request.getGroupId(), e);
                // 缓存更新失败不影响业务，只记录日志
            }
            // 通知 im-connect 更新群分片（新增成员）
            for (String newId : newMemberIds) {
                sendUserGroupCacheUpdatedEvent(
                        newId, List.of(request.getGroupId()), "GROUP_MEMBER_ADD");
            }
            groupSystemMsgService.sendSystemMessage(
                    request.getGroupId(), nicknamesOf(newMemberIds) + " 进群");
        }

        log.info("[添加群成员] 添加完成 - groupId:{}, successCount:{}",
                request.getGroupId(), successCount);
        return successCount;
    }

    @Override
    public GroupDTO getGroupByGroupId(String groupId) {
        log.info("[查询群组] 查询群组信息 - groupId:{}", groupId);

        LambdaQueryWrapper<ImGroup> queryWrapper = new LambdaQueryWrapper<>();
        queryWrapper.eq(ImGroup::getGroupId, groupId);
        queryWrapper.eq(ImGroup::getStatus, 1); // 只查询正常状态的群

        ImGroup imGroup = imGroupMapper.selectOne(queryWrapper);

        if (imGroup == null) {
            log.warn("[查询群组] 群组不存在 - groupId:{}", groupId);
            return null;
        }

        // warm 全员禁言缓存（供 im-connect 发送校验）
        try {
            groupInfoCacheService.upsertAllMuted(groupId, imGroup.getAllMuted());
        } catch (Exception ignore) {
        }

        return convertToDTO(imGroup);
    }

    @Override
    public boolean isActiveMember(String groupId, String userId) {
        if (groupId == null || groupId.trim().isEmpty()
                || userId == null || userId.trim().isEmpty()) {
            return false;
        }
        Long count = imGroupMemberMapper.selectCount(
                new LambdaQueryWrapper<ImGroupMember>()
                        .eq(ImGroupMember::getGroupId, groupId)
                        .eq(ImGroupMember::getUserId, userId)
                        .eq(ImGroupMember::getStatus, 1));
        return count != null && count > 0;
    }

    /** 批量取用户展示名（userFullName 优先，其次 userName；查不到退回 userId） */
    private String nicknamesOf(java.util.Collection<String> userIds) {
        if (userIds == null || userIds.isEmpty()) {
            return "";
        }
        try {
            List<ImUserDO> users = imUserMapper.selectList(
                    new LambdaQueryWrapper<ImUserDO>()
                            .in(ImUserDO::getUserId, userIds));
            java.util.Map<String, String> nameMap = users.stream()
                    .collect(java.util.stream.Collectors.toMap(
                            ImUserDO::getUserId,
                            u -> StringUtils.hasText(u.getUserFullName())
                                    ? u.getUserFullName()
                                    : (u.getUserName() == null ? "" : u.getUserName()),
                            (a, b) -> a));
            return userIds.stream()
                    .map(id -> {
                        String name = nameMap.get(id);
                        return (name == null || name.isEmpty()) ? id : name;
                    })
                    .collect(java.util.stream.Collectors.joining("、"));
        } catch (Exception e) {
            log.error("[群成员系统消息] 查询昵称失败", e);
            return String.join("、", userIds);
        }
    }

    /**
     * 群成员变更后通知 im-connect 刷新群分片。
     *
     * im-connect 的 UserGroupCacheUpdatedEventConsumer 消费后，对本地在线用户
     * 按 user:groups 重建 group:server:{groupId} 分片。缺这一步时：
     * - 退群/被踢后在线成员仍留在分片 → 仍收到群消息；
     * - 被重新拉回（含软删复活）后在线成员不在分片 → 群消息广播漏推（实锤）。
     */
    private void sendUserGroupCacheUpdatedEvent(String userId, List<String> groupIds, String reason) {
        try {
            UserGroupCacheUpdatedEvent event = UserGroupCacheUpdatedEvent.of(userId, groupIds, reason);
            ClusterEvent clusterEvent = new ClusterEvent();
            clusterEvent.setData(JSONUtil.toJsonStr(event));
            clusterEvent.setClusterEventType(ImConstant.ClusterEventTypeConstant.USER_GROUP_CACHE_UPDATED);
            rocketMqProducerWrap.sendClusterEvent(
                    ImConstant.TopicConstant.USER_GROUP_CACHE_UPDATED_TOPIC, clusterEvent, userId);
            log.info("[群成员缓存事件] 已发送 - userId:{}, groupIds:{}, reason:{}", userId, groupIds, reason);
        } catch (Exception e) {
            log.error("[群成员缓存事件] 发送失败 - userId:{}, reason:{}", userId, reason, e);
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public int removeGroupMembers(RemoveGroupMemberAO request) {
        log.info("[移除群成员] 开始移除群成员 - groupId:{}, memberCount:{}",
                request.getGroupId(), request.getMemberIds().size());

        int successCount = 0;

        // 1. 查询群组信息
        ImGroup imGroup = imGroupMapper.selectOne(
                new LambdaQueryWrapper<ImGroup>()
                        .eq(ImGroup::getGroupId, request.getGroupId())
                        .eq(ImGroup::getStatus, 1)
        );

        if (imGroup == null) {
            log.warn("[移除群成员] 群组不存在 - groupId:{}", request.getGroupId());
            return 0;
        }

        // 2. 校验操作人权限：群主(1)或管理员(2)才能踢人（与改资料/加成员一致，memberRole∈{1,2}）
        ImGroupMember operator = imGroupMemberMapper.selectOne(
                new LambdaQueryWrapper<ImGroupMember>()
                        .eq(ImGroupMember::getGroupId, request.getGroupId())
                        .eq(ImGroupMember::getUserId, request.getOperatorId())
                        .eq(ImGroupMember::getStatus, 1)
        );
        if (operator == null || operator.getMemberRole() == null
                || (operator.getMemberRole() != 1 && operator.getMemberRole() != 2)) {
            log.warn("[移除群成员] 操作人非群主/管理员，无权移除 - groupId:{}, operatorId:{}, role:{}",
                    request.getGroupId(), request.getOperatorId(),
                    operator == null ? null : operator.getMemberRole());
            return 0;
        }
        boolean operatorIsAdmin = operator.getMemberRole() == 2;

        // 3. 逐个移除群成员（按矩阵：不能踢自己/群主；管理员仅踢普通成员）
        List<String> actuallyRemoved = new ArrayList<>();
        for (String memberId : request.getMemberIds()) {
            try {
                // 不能踢自己
                if (memberId.equals(request.getOperatorId())) {
                    log.warn("[移除群成员] 不能移除自己 - groupId:{}, memberId:{}",
                            request.getGroupId(), memberId);
                    continue;
                }
                // 不能踢群主（按 ownerId）
                if (imGroup.getOwnerId().equals(memberId)) {
                    log.warn("[移除群成员] 不能移除群主 - groupId:{}, memberId:{}",
                            request.getGroupId(), memberId);
                    continue;
                }

                // 查询目标成员记录
                LambdaQueryWrapper<ImGroupMember> queryWrapper = new LambdaQueryWrapper<>();
                queryWrapper.eq(ImGroupMember::getGroupId, request.getGroupId());
                queryWrapper.eq(ImGroupMember::getUserId, memberId);
                queryWrapper.eq(ImGroupMember::getStatus, 1);

                ImGroupMember groupMember = imGroupMemberMapper.selectOne(queryWrapper);

                if (groupMember == null) {
                    log.warn("[移除群成员] 成员不在群中 - groupId:{}, memberId:{}",
                            request.getGroupId(), memberId);
                    continue;
                }

                Integer targetRole = groupMember.getMemberRole();
                // 不能踢群主（按角色，双保险）
                if (targetRole != null && targetRole == 1) {
                    log.warn("[移除群成员] 目标为群主角色，不可移除 - groupId:{}, memberId:{}",
                            request.getGroupId(), memberId);
                    continue;
                }
                // 管理员仅能踢普通成员(3)
                if (operatorIsAdmin && (targetRole == null || targetRole != 3)) {
                    log.warn("[移除群成员] 管理员只能移除普通成员 - groupId:{}, memberId:{}, targetRole:{}",
                            request.getGroupId(), memberId, targetRole);
                    continue;
                }

                // 更新状态为已退出
                groupMember.setStatus(2); // 已退出
                groupMember.setUpdateTime(java.time.LocalDateTime.now());
                int updateResult = imGroupMemberMapper.updateById(groupMember);

                if (updateResult > 0) {
                    successCount++;
                    actuallyRemoved.add(memberId);
                    log.info("[移除群成员] 成功移除成员 - groupId:{}, memberId:{}",
                            request.getGroupId(), memberId);
                }

            } catch (Exception e) {
                log.error("[移除群成员] 移除成员失败 - groupId:{}, memberId:{}",
                        request.getGroupId(), memberId, e);
            }
        }

        // 4. 更新群组的当前成员数（原子操作）
        if (successCount > 0) {
            imGroupMapper.incrementCurrentCount(request.getGroupId(), -successCount);

            // 5. 更新缓存：被踢成员退出群（user:groups）+ 角色缓存移除（group:members）
            try {
                userGroupCacheService.onBatchUserQuitGroup(actuallyRemoved, request.getGroupId());
                groupMembersCacheService.removeMembers(request.getGroupId(), actuallyRemoved);
                for (String removedUserId : actuallyRemoved) {
                    imGroupMsgReadWatermarkService.removeMemberWatermark(request.getGroupId(), removedUserId);
                }
                log.info("[移除群成员] 更新缓存成功 - groupId:{}, count:{}", request.getGroupId(), actuallyRemoved.size());
            } catch (Exception e) {
                log.error("[移除群成员] 更新缓存失败 - groupId:{}", request.getGroupId(), e);
                // 缓存更新失败不影响业务，只记录日志
            }
            // 通知 im-connect 更新群分片（被踢在线成员不应继续收到群消息）
            for (String removedUserId : actuallyRemoved) {
                sendUserGroupCacheUpdatedEvent(
                        removedUserId, List.of(request.getGroupId()), "GROUP_MEMBER_REMOVE");
            }
            groupSystemMsgService.sendSystemMessage(
                    request.getGroupId(), nicknamesOf(actuallyRemoved) + " 被移出群聊");
        }

        log.info("[移除群成员] 移除完成 - groupId:{}, successCount:{}", request.getGroupId(), successCount);
        return successCount;
    }

    @Override
    public List<GroupMemberDTO> getGroupMembers(String groupId) {
        log.info("[查询群成员] 查询群成员列表 - groupId:{}", groupId);

        // 查询群成员列表
        List<ImGroupMember> members = imGroupMemberMapper.selectMembersByGroupId(groupId);

        if (members == null || members.isEmpty()) {
            log.warn("[查询群成员] 群成员列表为空 - groupId:{}", groupId);
            return new ArrayList<>();
        }

        // 转换为DTO
        List<GroupMemberDTO> dtoList = members.stream()
                .map(this::convertToMemberDTO)
                .collect(Collectors.toList());

        // 批量查询用户信息，补充头像等字段
        List<String> userIds = dtoList.stream()
                .map(GroupMemberDTO::getUserId)
                .filter(id -> id != null && !id.isEmpty())
                .distinct()
                .collect(Collectors.toList());

        if (!userIds.isEmpty()) {
            List<ImUserDO> users = imUserMapper.selectList(
                    new LambdaQueryWrapper<ImUserDO>()
                            .in(ImUserDO::getUserId, userIds)
            );
            Map<String, ImUserDO> userMap = users.stream()
                    .collect(Collectors.toMap(ImUserDO::getUserId, user -> user, (a, b) -> a));

            for (GroupMemberDTO dto : dtoList) {
                ImUserDO user = userMap.get(dto.getUserId());
                if (user != null) {
                    dto.setUserName(user.getUserName());
                    dto.setUserFullName(user.getUserFullName());
                    if (StringUtils.hasText(user.getHeadImage())) {
                        String shortCode = java.util.Base64.getEncoder()
                                .encodeToString(user.getHeadImage().getBytes());
                        dto.setHeadImage(fileBaseUrl + "s/" + shortCode);
                    }
                }
            }
        }

        log.info("[查询群成员] 查询完成 - groupId:{}, count:{}", groupId, dtoList.size());

        // warm group:members 角色缓存（role:mute），供 im-connect 禁言/撤回校验（缓解冷缓存 mute 失效）
        try {
            for (GroupMemberDTO dto : dtoList) {
                if (dto.getUserId() != null && dto.getMemberRole() != null) {
                    groupMembersCacheService.upsertMember(groupId, dto.getUserId(),
                            dto.getMemberRole(), dto.getMuteFlag());
                }
            }
        } catch (Exception ignore) {
        }

        return dtoList;
    }

    @Override
    public List<GroupDTO> getGroupsByUserId(String userId) {
        log.info("[查询用户群组] 查询用户加入的所有群组 - userId:{}", userId);

        try {
            List<String> groupIds = imGroupMemberMapper.selectGroupIdsByUserId(userId);
            if (groupIds == null || groupIds.isEmpty()) {
                log.info("[查询用户群组] 用户未加入任何群 - userId:{}", userId);
                return new ArrayList<>();
            }

            List<GroupDTO> result = new ArrayList<>();
            for (String groupId : groupIds) {
                ImGroup group = imGroupMapper.selectOne(
                        new LambdaQueryWrapper<ImGroup>()
                                .eq(ImGroup::getGroupId, groupId)
                                .eq(ImGroup::getStatus, 1)
                );
                if (group != null) {
                    GroupDTO dto = new GroupDTO();
                    dto.setGroupId(group.getGroupId());
                    dto.setGroupName(group.getGroupName());
                    dto.setGroupAvatar(group.getGroupAvatar());
                    dto.setGroupDesc(group.getGroupDesc());
                    dto.setOwnerId(group.getOwnerId());
                    dto.setMaxMemberCount(group.getMaxMemberCount());
                    dto.setCurrentCount(group.getCurrentCount());
                    dto.setGroupType(group.getGroupType());
                    dto.setStatus(group.getStatus());
                    dto.setCreateTime(group.getCreateTime());
                    dto.setUpdateTime(group.getUpdateTime());
                    // 我在本群的角色（1群主/2管理员/3成员）：群列表入口判定审批权限用
                    ImGroupMember my = imGroupMemberMapper.selectOne(
                            new LambdaQueryWrapper<ImGroupMember>()
                                    .eq(ImGroupMember::getGroupId, group.getGroupId())
                                    .eq(ImGroupMember::getUserId, userId)
                                    .last("LIMIT 1")
                    );
                    dto.setMyRole(my != null && my.getMemberRole() != null ? my.getMemberRole() : 3);
                    result.add(dto);
                }
            }

            log.info("[查询用户群组] 查询完成 - userId:{}, count:{}", userId, result.size());
            return result;
        } catch (Exception e) {
            log.error("[查询用户群组] 查询失败 - userId:{}", userId, e);
            return new ArrayList<>();
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean dissolveGroup(String groupId, String operatorId) {
        log.info("[解散群组] 开始解散群组 - groupId:{}, operatorId:{}", groupId, operatorId);

        // 1. 查询群组信息
        ImGroup imGroup = imGroupMapper.selectOne(
                new LambdaQueryWrapper<ImGroup>()
                        .eq(ImGroup::getGroupId, groupId)
                        .eq(ImGroup::getStatus, 1)
        );

        if (imGroup == null) {
            log.warn("[解散群组] 群组不存在 - groupId:{}", groupId);
            return false;
        }

        // 2. 校验操作人是否为群主
        if (!imGroup.getOwnerId().equals(operatorId)) {
            log.warn("[解散群组] 操作人不是群主，无权解散 - groupId:{}, operatorId:{}, ownerId:{}",
                    groupId, operatorId, imGroup.getOwnerId());
            return false;
        }

        // 3. 更新群组状态为已解散
        imGroup.setStatus(2); // 已解散
        imGroup.setUpdateTime(new java.util.Date());
        int updateResult = imGroupMapper.updateById(imGroup);

        if (updateResult > 0) {
            log.info("[解散群组] 群组解散成功 - groupId:{}", groupId);

            // 3.5 先查询所有活跃成员（在改状态之前查，否则同一事务内查不到 status=1 的记录）
            List<String> allMemberIds = new ArrayList<>();
            try {
                List<ImGroupMember> allMembers = imGroupMemberMapper.selectList(
                        new LambdaQueryWrapper<ImGroupMember>()
                                .eq(ImGroupMember::getGroupId, groupId)
                                .eq(ImGroupMember::getStatus, 1)
                );
                if (allMembers != null) {
                    allMemberIds = allMembers.stream()
                            .map(ImGroupMember::getUserId)
                            .collect(Collectors.toList());
                }
            } catch (Exception e) {
                log.error("[解散群组] 查询成员失败 - groupId:{}", groupId, e);
            }

            // 3.6 将所有群成员状态更新为已解散（status=3）
            try {
                imGroupMemberMapper.update(null, new com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper<ImGroupMember>()
                        .eq(ImGroupMember::getGroupId, groupId)
                        .eq(ImGroupMember::getStatus, 1)
                        .set(ImGroupMember::getStatus, 3)
                        .set(ImGroupMember::getUpdateTime, java.time.LocalDateTime.now()));
                log.info("[解散群组] 所有成员状态已更新为解散 - groupId:{}", groupId);
            } catch (Exception e) {
                log.error("[解散群组] 更新成员状态失败 - groupId:{}", groupId, e);
            }

            // 清零成员数（合并到一次 update）
            imGroup.setCurrentCount(0);
            imGroup.setUpdateTime(new java.util.Date());
            imGroupMapper.updateById(imGroup);

            // 4. 更新缓存：清除所有成员的群列表
            try {
                if (!allMemberIds.isEmpty()) {
                    userGroupCacheService.onGroupDissolve(groupId, allMemberIds);
                    log.info("[解散群组] 更新缓存成功 - groupId:{}, memberCount:{}", groupId, allMemberIds.size());

                    // 清除整群角色缓存
                    groupMembersCacheService.dissolveGroup(groupId);
                    // 清除整群已读水位线缓存
                    imGroupMsgReadWatermarkService.removeGroupWatermarks(groupId);
                }
            } catch (Exception e) {
                log.error("[解散群组] 更新缓存失败 - groupId:{}", groupId, e);
            }

            return true;
        } else {
            log.error("[解散群组] 群组解散失败 - groupId:{}", groupId);
            return false;
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean quitGroup(String groupId, String userId) {
        log.info("[退出群组] 用户退出群组 - groupId:{}, userId:{}", groupId, userId);

        // 1. 查询群组信息
        ImGroup imGroup = imGroupMapper.selectOne(
                new LambdaQueryWrapper<ImGroup>()
                        .eq(ImGroup::getGroupId, groupId)
                        .eq(ImGroup::getStatus, 1)
        );

        if (imGroup == null) {
            log.warn("[退出群组] 群组不存在 - groupId:{}", groupId);
            return false;
        }

        // 2. 校验是否是群主（群主不能直接退出）
        if (imGroup.getOwnerId().equals(userId)) {
            log.warn("[退出群组] 群主不能直接退出，需要先转让群主或解散群组 - groupId:{}, userId:{}",
                    groupId, userId);
            return false;
        }

        // 3. 查询群成员记录
        ImGroupMember groupMember = imGroupMemberMapper.selectOne(
                new LambdaQueryWrapper<ImGroupMember>()
                        .eq(ImGroupMember::getGroupId, groupId)
                        .eq(ImGroupMember::getUserId, userId)
                        .eq(ImGroupMember::getStatus, 1)
        );

        if (groupMember == null) {
            log.warn("[退出群组] 用户不在群中 - groupId:{}, userId:{}", groupId, userId);
            return false;
        }

        // 4. 更新群成员状态为已退出
        groupMember.setStatus(2); // 已退出
        groupMember.setUpdateTime(java.time.LocalDateTime.now());
        int updateResult = imGroupMemberMapper.updateById(groupMember);

        if (updateResult > 0) {
            log.info("[退出群组] 退出群组成功 - groupId:{}, userId:{}", groupId, userId);

            // 5. 更新群组的当前成员数（原子操作）
            imGroupMapper.incrementCurrentCount(groupId, -1);

            // 6. 更新缓存：用户退出群
            try {
                userGroupCacheService.onUserQuitGroup(userId, groupId);
                log.info("[退出群组] 更新缓存成功 - userId:{}, groupId:{}", userId, groupId);

                // 角色缓存移除退群成员
                groupMembersCacheService.removeMembers(groupId, java.util.Collections.singletonList(userId));
                // 已读水位线缓存移除退群成员（Mongo 水位线保留）
                imGroupMsgReadWatermarkService.removeMemberWatermark(groupId, userId);
            } catch (Exception e) {
                log.error("[退出群组] 更新缓存失败 - userId:{}, groupId:{}", userId, groupId, e);
                // 缓存更新失败不影响业务，只记录日志
            }
            // 通知 im-connect 更新群分片（退群在线成员不应继续收到群消息）
            sendUserGroupCacheUpdatedEvent(userId, List.of(groupId), "GROUP_MEMBER_QUIT");

            return true;
        } else {
            log.error("[退出群组] 退出群组失败 - groupId:{}, userId:{}", groupId, userId);
            return false;
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean updateGroupInfo(UpdateGroupAO request) {
        log.info("[修改群资料] 开始 - groupId:{}, operatorId:{}", request.getGroupId(), request.getOperatorId());

        // 1. 查询群组（仅正常状态）
        ImGroup imGroup = imGroupMapper.selectOne(
                new LambdaQueryWrapper<ImGroup>()
                        .eq(ImGroup::getGroupId, request.getGroupId())
                        .eq(ImGroup::getStatus, 1)
        );
        if (imGroup == null) {
            log.warn("[修改群资料] 群组不存在 - groupId:{}", request.getGroupId());
            return false;
        }

        // 2. 权限校验：操作人必须是群主(1)或管理员(2)
        ImGroupMember operator = imGroupMemberMapper.selectOne(
                new LambdaQueryWrapper<ImGroupMember>()
                        .eq(ImGroupMember::getGroupId, request.getGroupId())
                        .eq(ImGroupMember::getUserId, request.getOperatorId())
                        .eq(ImGroupMember::getStatus, 1)
        );
        if (operator == null || operator.getMemberRole() == null
                || (operator.getMemberRole() != 1 && operator.getMemberRole() != 2)) {
            log.warn("[修改群资料] 无权限 - groupId:{}, operatorId:{}, role:{}",
                    request.getGroupId(), request.getOperatorId(),
                    operator == null ? null : operator.getMemberRole());
            return false;
        }

        // 3. 仅更新非 null 字段
        if (request.getGroupName() != null) {
            imGroup.setGroupName(request.getGroupName());
        }
        if (request.getGroupAvatar() != null) {
            imGroup.setGroupAvatar(request.getGroupAvatar());
        }
        if (request.getNotice() != null) {
            imGroup.setNotice(request.getNotice());
        }
        if (request.getGroupDesc() != null) {
            imGroup.setGroupDesc(request.getGroupDesc());
        }
        imGroup.setUpdateTime(new Date());

        // 4. 落库
        int updateResult = imGroupMapper.updateById(imGroup);
        if (updateResult > 0) {
            // 5. 广播系统消息（对齐微信：群名/公告/头像/简介变更应全员可见，
            //    不能只进群资料页才能看到；禁言/转让等已有各自广播）
            List<String> changes = new ArrayList<>();
            if (request.getGroupName() != null) {
                changes.add("群名称已更新");
            }
            if (request.getNotice() != null) {
                changes.add("群公告已更新");
            }
            if (request.getGroupAvatar() != null) {
                changes.add("群头像已更新");
            }
            if (request.getGroupDesc() != null) {
                changes.add("群简介已更新");
            }
            if (!changes.isEmpty()) {
                groupSystemMsgService.sendSystemMessage(
                        request.getGroupId(), String.join("、", changes));
            }
            log.info("[修改群资料] 成功 - groupId:{}", request.getGroupId());
            return true;
        }
        log.warn("[修改群资料] 落库未生效 - groupId:{}", request.getGroupId());
        return false;
    }

    @Override
    public boolean muteAll(String groupId, Integer allMuted, String operatorId) {
        log.info("[全员禁言] groupId={}, allMuted={}, operatorId={}", groupId, allMuted, operatorId);

        // 1. 查群
        ImGroup imGroup = imGroupMapper.selectOne(
                new LambdaQueryWrapper<ImGroup>()
                        .eq(ImGroup::getGroupId, groupId)
                        .eq(ImGroup::getStatus, 1));
        if (imGroup == null) {
            log.warn("[全员禁言] 群不存在 - groupId:{}", groupId);
            return false;
        }

        // 2. 校验操作人（群主/管理员）
        ImGroupMember operator = imGroupMemberMapper.selectOne(
                new LambdaQueryWrapper<ImGroupMember>()
                        .eq(ImGroupMember::getGroupId, groupId)
                        .eq(ImGroupMember::getUserId, operatorId)
                        .eq(ImGroupMember::getStatus, 1));
        if (operator == null || operator.getMemberRole() == null
                || (operator.getMemberRole() != 1 && operator.getMemberRole() != 2)) {
            log.warn("[全员禁言] 无权限 - groupId:{}, operatorId:{}, role:{}",
                    groupId, operatorId, operator == null ? null : operator.getMemberRole());
            return false;
        }

        // 3. 落库 all_muted
        int flag = (allMuted != null && allMuted == 1) ? 1 : 0;
        imGroup.setAllMuted(flag);
        imGroup.setUpdateTime(new Date());
        int updated = imGroupMapper.updateById(imGroup);
        if (updated <= 0) {
            log.warn("[全员禁言] 落库未生效 - groupId:{}", groupId);
            return false;
        }

        // 4. 写 group:info 缓存
        groupInfoCacheService.upsertAllMuted(groupId, flag);

        // 5. 广播系统消息
        String action = flag == 1 ? "全员禁言已开启" : "全员禁言已关闭";
        groupSystemMsgService.sendSystemMessage(groupId, action);

        log.info("[全员禁言] 成功 - groupId:{}, allMuted:{}", groupId, flag);
        return true;
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean transferOwner(TransferOwnerAO request) {
        String groupId = request.getGroupId();
        String operatorId = request.getOperatorId();
        String targetUserId = request.getTargetUserId();
        log.info("[转让群主] groupId={}, operatorId={}, targetUserId={}", groupId, operatorId, targetUserId);

        // 1. 查群
        ImGroup imGroup = imGroupMapper.selectOne(
                new LambdaQueryWrapper<ImGroup>()
                        .eq(ImGroup::getGroupId, groupId)
                        .eq(ImGroup::getStatus, 1));
        if (imGroup == null) {
            log.warn("[转让群主] 群不存在 - groupId:{}", groupId);
            return false;
        }
        // 2. 校验操作人是群主
        if (!imGroup.getOwnerId().equals(operatorId)) {
            log.warn("[转让群主] 操作人非群主 - groupId:{}, operatorId:{}, ownerId:{}",
                    groupId, operatorId, imGroup.getOwnerId());
            return false;
        }
        // 3. 不能转给自己
        if (targetUserId.equals(operatorId)) {
            log.warn("[转让群主] 不能转给自己 - groupId:{}, userId:{}", groupId, operatorId);
            return false;
        }
        // 4. 查目标在群
        ImGroupMember target = imGroupMemberMapper.selectOne(
                new LambdaQueryWrapper<ImGroupMember>()
                        .eq(ImGroupMember::getGroupId, groupId)
                        .eq(ImGroupMember::getUserId, targetUserId)
                        .eq(ImGroupMember::getStatus, 1));
        if (target == null) {
            log.warn("[转让群主] 目标不在群 - groupId:{}, targetUserId:{}", groupId, targetUserId);
            return false;
        }

        // 5. 事务三写：ownerId + 原群主 1→3 + 目标 →1(并解禁，群主不被禁言)
        imGroup.setOwnerId(targetUserId);
        imGroup.setUpdateTime(new Date());
        imGroupMapper.updateById(imGroup);

        imGroupMemberMapper.update(null,
                new com.baomidou.mybatisplus.core.conditions.update.UpdateWrapper<ImGroupMember>()
                        .eq("group_id", groupId)
                        .eq("user_id", operatorId)
                        .set("member_role", 3)
                        .set("update_time", java.time.LocalDateTime.now()));

        target.setMemberRole(1);
        target.setMuteFlag(0);
        target.setUpdateTime(java.time.LocalDateTime.now());
        imGroupMemberMapper.updateById(target);

        // 6. 刷新双方角色缓存（mute 归零：群主不被禁言）
        groupMembersCacheService.upsertMember(groupId, operatorId, 3, 0);
        groupMembersCacheService.upsertMember(groupId, targetUserId, 1, 0);

        // 7. 广播系统消息
        groupSystemMsgService.sendSystemMessage(groupId, "群主已转让");

        log.info("[转让群主] 成功 - groupId:{}, newOwner:{}", groupId, targetUserId);
        return true;
    }

    /**
     * 实体类转DTO
     */
    private GroupDTO convertToDTO(ImGroup imGroup) {
        GroupDTO dto = new GroupDTO();
        BeanUtils.copyProperties(imGroup, dto);
        return dto;
    }

    /**
     * 群成员实体类转DTO
     */
    private GroupMemberDTO convertToMemberDTO(ImGroupMember member) {
        GroupMemberDTO dto = new GroupMemberDTO();
        dto.setUserId(member.getUserId());
        dto.setGroupId(member.getGroupId());
        dto.setMemberRole(member.getMemberRole());
        dto.setMuteFlag(member.getMuteFlag());
        dto.setNickname(member.getNickname());
        dto.setJoinTime(member.getJoinTime());
        dto.setJoinType(member.getJoinType());
        dto.setStatus(member.getStatus());
        dto.setCreateTime(member.getCreateTime());
        return dto;
    }

    /**
     * 批量实体类转DTO
     */
    private List<GroupDTO> convertToDTOList(List<ImGroup> imGroups) {
        return imGroups.stream()
                .map(this::convertToDTO)
                .collect(Collectors.toList());
    }
}
