package com.xzll.business.service.impl;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.business.service.GroupMemberService;
import com.xzll.common.utils.RedissonUtils;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.util.CollectionUtils;

import jakarta.annotation.Resource;
import org.redisson.api.RedissonClient;
import org.redisson.api.RScoredSortedSet;
import org.redisson.client.codec.StringCodec;

import java.util.Collections;
import java.util.List;
import java.util.concurrent.TimeUnit;

/**
 * @Author: hzz
 * @Date: 2026-02-05
 * @Description: 群成员服务实现类（支持Redis缓存）
 */
@Service
@Slf4j
public class GroupMemberServiceImpl implements GroupMemberService {

    @Resource
    private ImGroupMemberMapper groupMemberMapper;

    @Resource
    private ImUserMapper imUserMapper;

    @Resource
    private RedissonUtils redissonUtils;

    @Resource
    private RedissonClient redissonClient;

    @Resource
    private com.xzll.business.service.GroupMembersCacheService groupMembersCacheService;

    @Resource
    private com.xzll.business.service.GroupSystemMsgService groupSystemMsgService;

    private static final String USER_GROUPS_CACHE_PREFIX = "user:groups:";
    private static final int CACHE_TTL_SECONDS = 86400; // 24小时

    @Override
    public List<String> selectGroupIdsByUserId(String userId) {
        try {
            if (userId == null || userId.isEmpty()) {
                log.warn("【群成员服务】查询用户群列表失败 - userId为空");
                return Collections.emptyList();
            }

            List<String> groupIds = groupMemberMapper.selectGroupIdsByUserId(userId);

            if (CollectionUtils.isEmpty(groupIds)) {
                log.debug("【群成员服务】用户未加入任何群 - userId:{}", userId);
                return Collections.emptyList();
            }

            // 查询成功后，写入Redis缓存（供connect服务查询）
            writeUserGroupsCache(userId, groupIds);

            log.debug("【群成员服务】查询用户群列表成功 - userId:{}, count:{}", userId, groupIds.size());
            return groupIds;

        } catch (Exception e) {
            log.error("【群成员服务】查询用户群列表失败 - userId:{}", userId, e);
            return Collections.emptyList();
        }
    }

    @Override
    public List<ImGroupMember> selectGroupsWithInfoByUserId(String userId) {
        try {
            if (userId == null || userId.isEmpty()) {
                log.warn("【群成员服务】查询用户群信息失败 - userId为空");
                return Collections.emptyList();
            }

            List<ImGroupMember> groups = groupMemberMapper.selectGroupsWithInfoByUserId(userId);

            if (CollectionUtils.isEmpty(groups)) {
                log.debug("【群成员服务】用户未加入任何群 - userId:{}", userId);
                return Collections.emptyList();
            }

            log.debug("【群成员服务】查询用户群信息成功 - userId:{}, count:{}", userId, groups.size());
            return groups;

        } catch (Exception e) {
            log.error("【群成员服务】查询用户群信息失败 - userId:{}", userId, e);
            return Collections.emptyList();
        }
    }

    /**
     * 添加群成员（同时维护Redis缓存）
     *
     * @param groupId   群ID
     * @param userId    用户ID
     * @param memberRole 成员角色：1-群主，2-管理员，3-普通成员
     */
    public void addGroupMember(String groupId, String userId, Integer memberRole) {
        try {
            // 1. 写数据库
            ImGroupMember member = new ImGroupMember();
            member.setGroupId(groupId);
            member.setUserId(userId);
            member.setMemberRole(memberRole);
            member.setJoinTime(System.currentTimeMillis());
            member.setJoinType(2); // 邀请加入
            member.setStatus(1); // 正常
            groupMemberMapper.insert(member);

            log.info("【群成员服务】添加群成员成功 - groupId:{}, userId:{}, role:{}", groupId, userId, memberRole);

            // 2. 删除Redis缓存（下次查询时会重新写入）
            deleteUserGroupsCache(userId);

        } catch (Exception e) {
            log.error("【群成员服务】添加群成员失败 - groupId:{}, userId:{}", groupId, userId, e);
            throw e;
        }
    }

    /**
     * 批量添加群成员（建群时使用）
     *
     * @param groupId   群ID
     * @param memberIds 成员ID列表（不含群主）
     * @param ownerId   群主ID
     * @return 成功添加的成员数量（含群主）
     */
    @Override
    public int batchAddGroupMembers(String groupId, List<String> memberIds, String ownerId) {
        if (ownerId == null || ownerId.isEmpty()) {
            log.warn("【群成员服务】批量添加群成员失败 - ownerId为空");
            return 0;
        }

        long startTime = System.currentTimeMillis();
        long joinTime = System.currentTimeMillis();

        // 构建完整成员列表：群主在前，其他成员在后，去重
        java.util.LinkedHashSet<String> allMemberIdSet = new java.util.LinkedHashSet<>();
        allMemberIdSet.add(ownerId);
        if (!CollectionUtils.isEmpty(memberIds)) {
            allMemberIdSet.addAll(memberIds);
        }
        // 移除重复的ownerId（如果memberIds中包含的话）
        allMemberIdSet.remove(ownerId);
        allMemberIdSet.add(ownerId);

        java.util.List<String> orderedMemberIds = new java.util.ArrayList<>(allMemberIdSet);
        // 确保owner在第一位
        if (!orderedMemberIds.get(0).equals(ownerId)) {
            orderedMemberIds.remove(ownerId);
            orderedMemberIds.add(0, ownerId);
        }

        log.info("【群成员服务】开始批量添加群成员 - groupId:{}, total:{}, ownerId:{}", groupId, orderedMemberIds.size(), ownerId);

        // 1. 构建所有成员实体
        java.time.LocalDateTime now = java.time.LocalDateTime.now();
        List<ImGroupMember> memberList = new java.util.ArrayList<>(orderedMemberIds.size());

        for (int i = 0; i < orderedMemberIds.size(); i++) {
            String userId = orderedMemberIds.get(i);

            // 群主（ownerId）角色为1，其他为普通成员
            Integer memberRole = userId.equals(ownerId) ? 1 : 3;

            ImGroupMember member = new ImGroupMember();
            member.setGroupId(groupId);
            member.setUserId(userId);
            member.setMemberRole(memberRole);
            member.setJoinTime(joinTime);
            member.setJoinType(1); // 主动加入（建群时的成员）
            member.setStatus(1); // 正常
            member.setCreateTime(now);
            member.setUpdateTime(now);

            memberList.add(member);
        }

        // 2. 使用 MyBatis-Plus 批量插入（一次性插入所有成员）
        try {
            // 手动构造批量插入SQL
            // 使用SqlSessionFactory批量插入（性能最好）
            if (!memberList.isEmpty()) {
                batchInsert(memberList);
            }

            long costTime = System.currentTimeMillis() - startTime;
            log.info("【群成员服务】批量添加群成员完成 - groupId:{}, total:{}, cost:{}ms",
                    groupId, memberList.size(), costTime);

            return memberList.size();

        } catch (Exception e) {
            log.error("【群成员服务】批量添加群成员失败 - groupId:{}", groupId, e);
            throw e;
        }
    }

    /**
     * 批量插入群成员（使用MyBatis foreach批量插入）
     *
     * @param memberList 成员列表
     */
    private void batchInsert(List<ImGroupMember> memberList) {
        if (CollectionUtils.isEmpty(memberList)) {
            return;
        }

        try {
            // 使用MyBatis的批量插入（一条SQL插入所有成员）
            groupMemberMapper.batchInsert(memberList);

            log.debug("【群成员服务】批量插入成功 - count:{}", memberList.size());

        } catch (Exception e) {
            log.error("【群成员服务】批量插入失败", e);
            throw e;
        }
    }

    /**
     * 移除群成员（同时维护Redis缓存）
     *
     * @param groupId 群ID
     * @param userId  用户ID
     */
    public void removeGroupMember(String groupId, String userId) {
        try {
            // 1. 更新数据库（软删除，设置status=2）
            LambdaQueryWrapper<ImGroupMember> wrapper = Wrappers.lambdaQuery();
            wrapper.eq(ImGroupMember::getGroupId, groupId)
                    .eq(ImGroupMember::getUserId, userId);

            ImGroupMember member = new ImGroupMember();
            member.setStatus(2); // 已退出
            groupMemberMapper.update(member, wrapper);

            log.info("【群成员服务】移除群成员成功 - groupId:{}, userId:{}", groupId, userId);

            // 2. 删除Redis缓存
            deleteUserGroupsCache(userId);

        } catch (Exception e) {
            log.error("【群成员服务】移除群成员失败 - groupId:{}, userId:{}", groupId, userId, e);
            throw e;
        }
    }

    /**
     * 用户主动退出群
     *
     * @param groupId 群ID
     * @param userId  用户ID
     */
    public void quitGroup(String groupId, String userId) {
        try {
            // 1. 更新数据库
            LambdaQueryWrapper<ImGroupMember> wrapper = Wrappers.lambdaQuery();
            wrapper.eq(ImGroupMember::getGroupId, groupId)
                    .eq(ImGroupMember::getUserId, userId);

            ImGroupMember member = new ImGroupMember();
            member.setStatus(2); // 已退出
            groupMemberMapper.update(member, wrapper);

            log.info("【群成员服务】用户退群成功 - groupId:{}, userId:{}", groupId, userId);

            // 2. 删除Redis缓存
            deleteUserGroupsCache(userId);

        } catch (Exception e) {
            log.error("【群成员服务】用户退群失败 - groupId:{}, userId:{}", groupId, userId, e);
            throw e;
        }
    }

    /**
     * 写入用户群列表缓存（使用SortedSet格式，与connect模块兼容）
     *
     * @param userId   用户ID
     * @param groupIds 群ID列表
     */
    private void writeUserGroupsCache(String userId, List<String> groupIds) {
        try {
            String cacheKey = USER_GROUPS_CACHE_PREFIX + userId;

            // 使用SortedSet格式写入，与GroupServerMemberServiceImpl的读取方式兼容
            RScoredSortedSet<String> sortedSet = redissonClient.getScoredSortedSet(cacheKey, StringCodec.INSTANCE);

            // 使用当前时间戳作为score，确保可以按时间排序
            long currentTime = System.currentTimeMillis();
            for (String groupId : groupIds) {
                sortedSet.add(currentTime, groupId);
            }

            // 设置过期时间（24小时）
            sortedSet.expire(CACHE_TTL_SECONDS, TimeUnit.SECONDS);

            log.debug("【群成员服务】写入用户群列表缓存成功 - userId:{}, count:{}, ttl:{}s",
                    userId, groupIds.size(), CACHE_TTL_SECONDS);

        } catch (Exception e) {
            log.warn("【群成员服务】写入用户群列表缓存失败 - userId:{}", userId, e);
            // 缓存写入失败不影响主流程
        }
    }

    /**
     * 删除用户群列表缓存（用户加群/退群时调用）
     *
     * @param userId 用户ID
     */
    public void deleteUserGroupsCache(String userId) {
        try {
            String cacheKey = USER_GROUPS_CACHE_PREFIX + userId;
            boolean deleted = redissonUtils.delete(cacheKey);

            if (deleted) {
                log.info("【群成员服务】删除用户群列表缓存成功 - userId:{}", userId);
            } else {
                log.debug("【群成员服务】用户群列表缓存不存在 - userId:{}", userId);
            }

        } catch (Exception e) {
            log.warn("【群成员服务】删除用户群列表缓存失败 - userId:{}", userId, e);
            // 缓存删除失败不影响主流程
        }
    }

    @Override
    public void updateMemberRole(String groupId, String userId, String role, String operatorId) {
        log.info("【群成员服务】更新成员角色 - groupId={}, userId={}, role={}, operatorId={}", groupId, userId, role, operatorId);

        // 1. 校验操作人是否是群主
        LambdaQueryWrapper<ImGroupMember> opWrapper = Wrappers.lambdaQuery();
        opWrapper.eq(ImGroupMember::getGroupId, groupId)
                .eq(ImGroupMember::getUserId, operatorId)
                .eq(ImGroupMember::getStatus, 1);
        ImGroupMember operator = groupMemberMapper.selectOne(opWrapper);
        if (operator == null || operator.getMemberRole() != 1) {
            throw new RuntimeException("只有群主才能修改成员角色");
        }

        // 2. 不能修改自己的角色
        if (userId.equals(operatorId)) {
            throw new RuntimeException("不能修改自己的角色");
        }

        // 3. 查找目标成员
        LambdaQueryWrapper<ImGroupMember> targetWrapper = Wrappers.lambdaQuery();
        targetWrapper.eq(ImGroupMember::getGroupId, groupId)
                .eq(ImGroupMember::getUserId, userId)
                .eq(ImGroupMember::getStatus, 1);
        ImGroupMember target = groupMemberMapper.selectOne(targetWrapper);
        if (target == null) {
            throw new RuntimeException("目标用户不在群中");
        }

        // 4. 更新角色（role: "owner"=1, "admin"=2, "member"=3）
        int roleCode;
        switch (role) {
            case "owner": roleCode = 1; break;
            case "admin": roleCode = 2; break;
            case "member": roleCode = 3; break;
            default: throw new RuntimeException("无效的角色: " + role);
        }
        target.setMemberRole(roleCode);
        target.setUpdateTime(java.time.LocalDateTime.now());

        LambdaQueryWrapper<ImGroupMember> updateWrapper = Wrappers.lambdaQuery();
        updateWrapper.eq(ImGroupMember::getGroupId, groupId)
                .eq(ImGroupMember::getUserId, userId);
        groupMemberMapper.update(target, updateWrapper);

        // 5. 清除缓存
        deleteUserGroupsCache(userId);

        // 刷新群成员角色缓存，使撤回/禁言等角色校验读到新角色
        groupMembersCacheService.upsertMember(groupId, userId, roleCode, target.getMuteFlag());

        // 5.5 广播系统消息（会话内可见，避免只能去群资料才能发现）
        String targetName = nicknamesOf(java.util.List.of(userId));
        String action = targetName + (roleCode == 2 ? " 被设为管理员" : " 被取消管理员");
        groupSystemMsgService.sendSystemMessage(groupId, action);

        log.info("【群成员服务】更新成员角色成功 - groupId={}, userId={}, newRole={}", groupId, userId, role);
    }

    /** 批量取用户展示名（userFullName 优先，其次 userName；查不到退回 userId） */
    private String nicknamesOf(java.util.Collection<String> userIds) {
        if (userIds == null || userIds.isEmpty()) {
            return "";
        }
        try {
            List<com.xzll.common.pojo.entity.ImUserDO> users = imUserMapper.selectList(
                    Wrappers.lambdaQuery(com.xzll.common.pojo.entity.ImUserDO.class)
                            .in(com.xzll.common.pojo.entity.ImUserDO::getUserId, userIds));
            java.util.Map<String, String> nameMap = users.stream()
                    .collect(java.util.stream.Collectors.toMap(
                            com.xzll.common.pojo.entity.ImUserDO::getUserId,
                            u -> org.springframework.util.StringUtils.hasText(u.getUserFullName())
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
            log.error("【群成员服务】查询昵称失败", e);
            return String.join("、", userIds);
        }
    }

    @Override
    public void muteMember(String groupId, String userId, Integer muteFlag, String operatorId) {
        log.info("【群成员服务】单人禁言 - groupId={}, userId={}, muteFlag={}, operatorId={}",
                groupId, userId, muteFlag, operatorId);

        // 1. 校验操作人权限（群主/管理员）
        ImGroupMember operator = selectMember(groupId, operatorId);
        if (operator == null || operator.getMemberRole() == null
                || (operator.getMemberRole() != 1 && operator.getMemberRole() != 2)) {
            throw new RuntimeException("无权禁言：操作人非群主/管理员");
        }
        boolean operatorIsAdmin = operator.getMemberRole() == 2;

        // 2. 不能禁言自己
        if (userId.equals(operatorId)) {
            throw new RuntimeException("不能禁言自己");
        }

        // 3. 查目标成员
        ImGroupMember target = selectMember(groupId, userId);
        if (target == null) {
            throw new RuntimeException("目标成员不在群中");
        }

        // 4. 不能禁言群主
        if (target.getMemberRole() != null && target.getMemberRole() == 1) {
            throw new RuntimeException("不能禁言群主");
        }

        // 5. 管理员仅能禁言普通成员
        if (operatorIsAdmin && (target.getMemberRole() == null || target.getMemberRole() != 3)) {
            throw new RuntimeException("管理员仅能禁言普通成员");
        }

        // 6. 落库 mute_flag
        int flag = (muteFlag != null && muteFlag == 1) ? 1 : 0;
        target.setMuteFlag(flag);
        target.setUpdateTime(java.time.LocalDateTime.now());
        LambdaQueryWrapper<ImGroupMember> updateWrapper = Wrappers.lambdaQuery();
        updateWrapper.eq(ImGroupMember::getGroupId, groupId)
                .eq(ImGroupMember::getUserId, userId);
        groupMemberMapper.update(target, updateWrapper);

        // 7. 刷新角色缓存（role:mute）
        groupMembersCacheService.upsertMember(groupId, userId, target.getMemberRole(), flag);

        // 8. 广播系统消息
        String action = flag == 1 ? "成员已被禁言" : "成员已被解除禁言";
        groupSystemMsgService.sendSystemMessage(groupId, action);

        log.info("【群成员服务】单人禁言成功 - groupId={}, userId={}, muteFlag={}", groupId, userId, flag);
    }

    /**
     * 查询单个群成员（status 不限，由调用方判断）
     */
    private ImGroupMember selectMember(String groupId, String userId) {
        LambdaQueryWrapper<ImGroupMember> wrapper = Wrappers.lambdaQuery();
        wrapper.eq(ImGroupMember::getGroupId, groupId)
                .eq(ImGroupMember::getUserId, userId)
                .eq(ImGroupMember::getStatus, 1);
        return groupMemberMapper.selectOne(wrapper);
    }
}
