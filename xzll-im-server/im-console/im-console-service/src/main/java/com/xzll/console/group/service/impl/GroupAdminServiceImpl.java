package com.xzll.console.group.service.impl;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.utils.RedissonUtils;
import com.xzll.console.entity.ImUserDO;
import com.xzll.console.group.entity.ImGroupDO;
import com.xzll.console.group.entity.ImGroupMemberDO;
import com.xzll.console.group.mapper.ImGroupMapper;
import com.xzll.console.group.mapper.ImGroupMemberMapper;
import com.xzll.console.group.service.GroupAdminService;
import com.xzll.console.group.vo.GroupMemberVO;
import com.xzll.console.group.vo.GroupVO;
import com.xzll.console.mapper.ImUserMapper;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.BeanUtils;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

import java.time.LocalDateTime;
import java.util.Date;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;

/**
 * @Author: hzz
 * @Date: 2026/08/31
 * @Description: 群管理服务实现
 */
@Slf4j
@Service
public class GroupAdminServiceImpl implements GroupAdminService {

    @Resource
    private ImGroupMapper imGroupMapper;

    @Resource
    private ImGroupMemberMapper imGroupMemberMapper;

    @Resource
    private ImUserMapper imUserMapper;

    @Resource
    private RedissonUtils redissonUtils;

    @Override
    public Page<GroupVO> pageGroups(Integer current, Integer size, String keyword, Integer status) {
        Page<ImGroupDO> page = new Page<>(current, size);

        LambdaQueryWrapper<ImGroupDO> wrapper = new LambdaQueryWrapper<>();
        // 关键词：群ID/群名称模糊
        if (StringUtils.hasText(keyword)) {
            wrapper.and(w -> w
                    .like(ImGroupDO::getGroupId, keyword)
                    .or().like(ImGroupDO::getGroupName, keyword)
            );
        }
        // 状态筛选：空=全部
        if (status != null) {
            wrapper.eq(ImGroupDO::getStatus, status);
        }
        wrapper.orderByDesc(ImGroupDO::getCreateTime);

        Page<ImGroupDO> result = imGroupMapper.selectPage(page, wrapper);

        // 联查群主信息（昵称/头像，IN 批量）
        List<String> ownerIds = result.getRecords().stream()
                .map(ImGroupDO::getOwnerId)
                .distinct()
                .collect(Collectors.toList());
        Map<String, ImUserDO> ownerMap = getUserMap(ownerIds);

        Page<GroupVO> voPage = new Page<>(result.getCurrent(), result.getSize(), result.getTotal());
        List<GroupVO> voList = result.getRecords().stream()
                .map(g -> convertToGroupVO(g, ownerMap))
                .collect(Collectors.toList());
        voPage.setRecords(voList);

        return voPage;
    }

    @Override
    public GroupVO getGroupDetail(String groupId) {
        LambdaQueryWrapper<ImGroupDO> wrapper = new LambdaQueryWrapper<>();
        wrapper.eq(ImGroupDO::getGroupId, groupId);
        ImGroupDO group = imGroupMapper.selectOne(wrapper);

        if (group == null) {
            return null;
        }

        Map<String, ImUserDO> ownerMap = getUserMap(List.of(group.getOwnerId()));
        return convertToGroupVO(group, ownerMap);
    }

    @Override
    public Page<GroupMemberVO> pageGroupMembers(String groupId, Integer current, Integer size) {
        Page<ImGroupMemberDO> page = new Page<>(current, size);

        // 只查有效成员 status=1
        LambdaQueryWrapper<ImGroupMemberDO> wrapper = new LambdaQueryWrapper<>();
        wrapper.eq(ImGroupMemberDO::getGroupId, groupId)
                .eq(ImGroupMemberDO::getStatus, 1);
        wrapper.orderByAsc(ImGroupMemberDO::getMemberRole);

        Page<ImGroupMemberDO> result = imGroupMemberMapper.selectPage(page, wrapper);

        // 联查用户信息（IN 批量）
        List<String> userIds = result.getRecords().stream()
                .map(ImGroupMemberDO::getUserId)
                .distinct()
                .collect(Collectors.toList());
        Map<String, ImUserDO> userMap = getUserMap(userIds);

        Page<GroupMemberVO> voPage = new Page<>(result.getCurrent(), result.getSize(), result.getTotal());
        List<GroupMemberVO> voList = result.getRecords().stream()
                .map(m -> convertToMemberVO(m, userMap))
                .collect(Collectors.toList());
        voPage.setRecords(voList);

        return voPage;
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public void dissolveGroup(String groupId, String reason, String adminId) {
        log.info("解散群: groupId={}, reason={}, adminId={}", groupId, reason, adminId);

        // 1. 查询群信息（仅正常群可解散）
        ImGroupDO group = imGroupMapper.selectOne(
                new LambdaQueryWrapper<ImGroupDO>()
                        .eq(ImGroupDO::getGroupId, groupId)
                        .eq(ImGroupDO::getStatus, 1)
        );
        if (group == null) {
            log.warn("解散群失败，群不存在或已解散: groupId={}", groupId);
            throw new RuntimeException("群不存在或已解散");
        }

        // 2. 群状态置为已解散
        group.setStatus(2);
        group.setUpdateTime(new Date());
        imGroupMapper.updateById(group);

        // 3. 先查活跃成员（status=1），用于缓存清理
        List<ImGroupMemberDO> activeMembers = imGroupMemberMapper.selectList(
                new LambdaQueryWrapper<ImGroupMemberDO>()
                        .eq(ImGroupMemberDO::getGroupId, groupId)
                        .eq(ImGroupMemberDO::getStatus, 1)
        );
        List<String> activeUserIds = activeMembers.stream()
                .map(ImGroupMemberDO::getUserId)
                .collect(Collectors.toList());

        // 4. 批量将成员状态 1→3（已解散）
        imGroupMemberMapper.update(null, new LambdaUpdateWrapper<ImGroupMemberDO>()
                .eq(ImGroupMemberDO::getGroupId, groupId)
                .eq(ImGroupMemberDO::getStatus, 1)
                .set(ImGroupMemberDO::getStatus, 3)
                .set(ImGroupMemberDO::getUpdateTime, LocalDateTime.now()));

        // 5. 清零群成员数
        group.setCurrentCount(0);
        group.setUpdateTime(new Date());
        imGroupMapper.updateById(group);

        // 6. 清理 Redis 缓存（在事务提交前执行；失败时异常向上抛出触发事务回滚，
        //    避免“数据库已解散、缓存仍是旧群状态”的假成功）
        for (String uid : activeUserIds) {
            redissonUtils.deleteString(buildUserGroupsKey(uid));
        }
        redissonUtils.deleteString(buildGroupMembersKey(groupId));
        redissonUtils.deleteString(buildGroupInfoKey(groupId));
        log.info("解散群缓存清理完成: groupId={}, memberCount={}", groupId, activeUserIds.size());

        log.info("解散群成功: groupId={}", groupId);
    }

    /**
     * 批量获取用户信息映射（userId -> ImUserDO）
     */
    private Map<String, ImUserDO> getUserMap(List<String> userIds) {
        if (userIds == null || userIds.isEmpty()) {
            return new HashMap<>();
        }

        LambdaQueryWrapper<ImUserDO> wrapper = new LambdaQueryWrapper<>();
        wrapper.in(ImUserDO::getUserId, userIds)
                .select(ImUserDO::getUserId, ImUserDO::getUserName, ImUserDO::getUserFullName, ImUserDO::getHeadImage);

        List<ImUserDO> users = imUserMapper.selectList(wrapper);

        return users.stream()
                .collect(Collectors.toMap(ImUserDO::getUserId, u -> u, (v1, v2) -> v1));
    }

    /**
     * 群DO转VO
     */
    private GroupVO convertToGroupVO(ImGroupDO group, Map<String, ImUserDO> ownerMap) {
        GroupVO vo = new GroupVO();
        BeanUtils.copyProperties(group, vo);

        ImUserDO owner = ownerMap.get(group.getOwnerId());
        if (owner != null) {
            vo.setOwnerName(owner.getUserFullName());
            vo.setOwnerAvatar(owner.getHeadImage());
        } else {
            vo.setOwnerName("");
        }

        vo.setStatusDesc(statusDesc(group.getStatus()));

        return vo;
    }

    /**
     * 群成员DO转VO
     */
    private GroupMemberVO convertToMemberVO(ImGroupMemberDO member, Map<String, ImUserDO> userMap) {
        GroupMemberVO vo = new GroupMemberVO();
        BeanUtils.copyProperties(member, vo);

        vo.setMemberRoleDesc(memberRoleDesc(member.getMemberRole()));

        ImUserDO user = userMap.get(member.getUserId());
        if (user != null) {
            vo.setUserName(user.getUserName());
            vo.setUserFullName(user.getUserFullName());
            // headImage 是 Base64 短码存储，管理端展示原样返回，前端处理 URL
            vo.setHeadImage(user.getHeadImage());
        }

        return vo;
    }

    /**
     * 群状态描述映射：1-正常，2-已解散
     */
    static String statusDesc(Integer status) {
        if (status == null) {
            return "未知";
        }
        switch (status) {
            case 1: return "正常";
            case 2: return "已解散";
            default: return "未知";
        }
    }

    /**
     * 成员角色描述映射：1-群主，2-管理员，3-普通
     */
    static String memberRoleDesc(Integer memberRole) {
        if (memberRole == null) {
            return "未知";
        }
        switch (memberRole) {
            case 1: return "群主";
            case 2: return "管理员";
            case 3: return "普通";
            default: return "未知";
        }
    }

    /**
     * 用户群列表缓存 key
     */
    static String buildUserGroupsKey(String userId) {
        return ImConstant.RedisKeyConstant.USER_GROUPS_CACHE_PREFIX + userId;
    }

    /**
     * 群成员列表缓存 key
     */
    static String buildGroupMembersKey(String groupId) {
        return ImConstant.RedisKeyConstant.GROUP_MEMBERS_PREFIX + groupId;
    }

    /**
     * 群信息缓存 key
     */
    static String buildGroupInfoKey(String groupId) {
        return ImConstant.RedisKeyConstant.GROUP_INFO_PREFIX + groupId;
    }

}
