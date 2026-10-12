package com.xzll.business.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.xzll.business.dto.response.GroupJoinRequestDTO;
import com.xzll.business.dto.response.PlazaGroupDTO;
import com.xzll.business.entity.mysql.ImGroup;
import com.xzll.business.entity.mysql.ImGroupJoinRequest;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupJoinRequestMapper;
import com.xzll.business.mapper.ImGroupMapper;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.common.pojo.entity.ImUserDO;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.stream.Collectors;

/**
 * @Author: hzz
 * @Date: 2026-08-20
 * @Description: 群广场服务（ch7 D4）：
 * 推荐群聚合（按分类：同城/兴趣，复用 im_group 表）+ 主动加入
 */
@Slf4j
@Service
public class PlazaService {

    private static final int RECOMMEND_LIMIT = 20;

    /**
     * 同城关键词（群名包含即归入「同城群组」；其余归「兴趣圈子」）
     */
    private static final List<String> CITY_KEYWORDS = List.of(
            "同城", "深圳", "北京", "上海", "广州", "杭州", "成都", "武汉", "南京", "西安", "重庆", "长沙");

    @Resource
    private ImGroupMapper imGroupMapper;

    @Resource
    private ImGroupMemberMapper imGroupMemberMapper;

    @Resource
    private ImGroupJoinRequestMapper groupJoinRequestMapper;

    @Resource
    private ImUserMapper userMapper;

    @Resource
    private UserGroupCacheService userGroupCacheService;

    @Resource
    private GroupMembersCacheService groupMembersCacheService;

    /**
     * 群名分类纯函数：含同城关键词 → city，否则 → interest
     */
    public static String classifyCategory(String groupName) {
        if (groupName == null || groupName.isEmpty()) {
            return "interest";
        }
        for (String keyword : CITY_KEYWORDS) {
            if (groupName.contains(keyword)) {
                return "city";
            }
        }
        return "interest";
    }

    /**
     * 推荐群列表：正常状态的群按成员数倒序取前 N，附带当前用户是否已加入
     */
    public List<PlazaGroupDTO> listRecommendedGroups(String userId) {
        List<ImGroup> groups = imGroupMapper.selectList(
                new LambdaQueryWrapper<ImGroup>()
                        .eq(ImGroup::getStatus, 1)
                        .orderByDesc(ImGroup::getCurrentCount)
                        .last("LIMIT " + RECOMMEND_LIMIT)
        );

        Set<String> joinedGroupIds = new HashSet<>();
        if (userId != null && !groups.isEmpty()) {
            List<String> groupIds = groups.stream()
                    .map(ImGroup::getGroupId)
                    .collect(Collectors.toList());
            List<ImGroupMember> members = imGroupMemberMapper.selectList(
                    new LambdaQueryWrapper<ImGroupMember>()
                            .in(ImGroupMember::getGroupId, groupIds)
                            .eq(ImGroupMember::getUserId, userId)
                            .eq(ImGroupMember::getStatus, 1)
            );
            joinedGroupIds = members.stream()
                    .map(ImGroupMember::getGroupId)
                    .collect(Collectors.toSet());
        }

        List<PlazaGroupDTO> result = new ArrayList<>();
        for (ImGroup group : groups) {
            PlazaGroupDTO dto = new PlazaGroupDTO();
            dto.setGroupId(group.getGroupId());
            dto.setGroupName(group.getGroupName());
            dto.setMemberCount(group.getCurrentCount());
            dto.setIcon(group.getGroupAvatar() != null ? group.getGroupAvatar() : "");
            dto.setCategory(classifyCategory(group.getGroupName()));
            // 在线人数预留：服务端暂未接入在线统计，恒为 0（客户端为 0 时不展示）
            dto.setOnlineCount(0);
            dto.setJoined(joinedGroupIds.contains(group.getGroupId()));
            result.add(dto);
        }
        return result;
    }

    /**
     * 发起入群申请（审核制，微信式）：群不存在 / 已在群内 / 已有待审 直接友好拒绝，否则落待审记录。
     * 「通知」走客户端轮询 pendingJoinCount（badge），最小闭环不引入 push。
     */
    public String createJoinRequest(String groupId, String userId, String message) {
        ImGroup group = imGroupMapper.selectOne(
                new LambdaQueryWrapper<ImGroup>()
                        .eq(ImGroup::getGroupId, groupId)
                        .eq(ImGroup::getStatus, 1)
        );
        if (group == null) {
            throw new RuntimeException("群组不存在或已解散");
        }

        ImGroupMember member = imGroupMemberMapper.selectOne(
                new LambdaQueryWrapper<ImGroupMember>()
                        .eq(ImGroupMember::getGroupId, groupId)
                        .eq(ImGroupMember::getUserId, userId)
        );
        if (member != null && member.getStatus() != null && member.getStatus() == 1) {
            throw new RuntimeException("你已加入该群");
        }

        ImGroupJoinRequest pending = groupJoinRequestMapper.selectOne(
                new LambdaQueryWrapper<ImGroupJoinRequest>()
                        .eq(ImGroupJoinRequest::getGroupId, groupId)
                        .eq(ImGroupJoinRequest::getUserId, userId)
                        .eq(ImGroupJoinRequest::getStatus, 0)
                        .last("LIMIT 1")
        );
        if (pending != null) {
            throw new RuntimeException("已申请加入该群，等待群主确认");
        }

        String requestId = java.util.UUID.randomUUID().toString();
        ImGroupJoinRequest request = new ImGroupJoinRequest();
        request.setRequestId(requestId);
        request.setGroupId(groupId);
        request.setUserId(userId);
        request.setMessage(message);
        request.setStatus(0);
        request.setCreateTime(LocalDateTime.now());
        request.setUpdateTime(LocalDateTime.now());
        groupJoinRequestMapper.insert(request);
        log.info("[群广场] 入群申请已提交 - requestId:{}, groupId:{}, userId:{}", requestId, groupId, userId);
        return requestId;
    }

    /**
     * 群主查自己群的待审列表（校验当前用户是群主）
     */
    public List<GroupJoinRequestDTO> listPendingRequests(String ownerUserId, String groupId) {
        ImGroup group = requireGroupOwner(ownerUserId, groupId);
        List<ImGroupJoinRequest> requests = groupJoinRequestMapper.selectList(
                new LambdaQueryWrapper<ImGroupJoinRequest>()
                        .eq(ImGroupJoinRequest::getGroupId, groupId)
                        .eq(ImGroupJoinRequest::getStatus, 0)
                        .orderByDesc(ImGroupJoinRequest::getCreateTime)
        );
        return toDTOs(requests, Map.of(group.getGroupId(), group.getGroupName()));
    }

    /**
     * 群主审批：同意则落 im_group_member（复用原加入逻辑）并置 status=1；拒绝置 status=2。
     */
    public boolean handleJoinRequest(String ownerUserId, String requestId, boolean approve) {
        ImGroupJoinRequest request = groupJoinRequestMapper.selectOne(
                new LambdaQueryWrapper<ImGroupJoinRequest>()
                        .eq(ImGroupJoinRequest::getRequestId, requestId)
                        .last("LIMIT 1")
        );
        if (request == null) {
            throw new RuntimeException("入群申请不存在");
        }
        if (request.getStatus() != null && request.getStatus() != 0) {
            throw new RuntimeException("该申请已处理");
        }
        requireGroupOwner(ownerUserId, request.getGroupId());

        if (approve) {
            addMemberToGroup(request.getGroupId(), request.getUserId());
        }
        request.setStatus(approve ? 1 : 2);
        request.setHandleTime(LocalDateTime.now());
        request.setUpdateTime(LocalDateTime.now());
        groupJoinRequestMapper.updateById(request);
        log.info("[群广场] 入群申请已处理 - requestId:{}, approve:{}, owner:{}", requestId, approve, ownerUserId);
        return true;
    }

    /**
     * 我发出的入群申请及状态（客户端按钮态：申请中/已加入/被拒绝）
     */
    public List<GroupJoinRequestDTO> myJoinRequests(String userId) {
        List<ImGroupJoinRequest> requests = groupJoinRequestMapper.selectList(
                new LambdaQueryWrapper<ImGroupJoinRequest>()
                        .eq(ImGroupJoinRequest::getUserId, userId)
                        .orderByDesc(ImGroupJoinRequest::getCreateTime)
                        .last("LIMIT 100")
        );
        if (requests.isEmpty()) {
            return List.of();
        }
        Set<String> groupIds = requests.stream().map(ImGroupJoinRequest::getGroupId).collect(Collectors.toSet());
        Map<String, String> groupNames = imGroupMapper.selectList(
                        new LambdaQueryWrapper<ImGroup>().in(ImGroup::getGroupId, groupIds))
                .stream().collect(Collectors.toMap(ImGroup::getGroupId, g -> g.getGroupName() != null ? g.getGroupName() : "", (a, b) -> a));
        return toDTOs(requests, groupNames);
    }

    /**
     * 我管理的群（群主 + 管理员）待审总数（badge 用）
     */
    public long pendingJoinCount(String ownerUserId) {
        Set<String> groupIds = imGroupMapper.selectList(
                        new LambdaQueryWrapper<ImGroup>()
                                .eq(ImGroup::getOwnerId, ownerUserId)
                                .eq(ImGroup::getStatus, 1))
                .stream().map(ImGroup::getGroupId).collect(Collectors.toSet());
        // 管理员身份的群也计入（memberRole=2）
        groupIds.addAll(imGroupMemberMapper.selectList(
                        new LambdaQueryWrapper<ImGroupMember>()
                                .eq(ImGroupMember::getUserId, ownerUserId)
                                .eq(ImGroupMember::getMemberRole, 2))
                .stream().map(ImGroupMember::getGroupId).collect(Collectors.toSet()));
        if (groupIds.isEmpty()) {
            return 0;
        }
        return groupJoinRequestMapper.selectCount(
                new LambdaQueryWrapper<ImGroupJoinRequest>()
                        .in(ImGroupJoinRequest::getGroupId, groupIds)
                        .eq(ImGroupJoinRequest::getStatus, 0)
        );
    }

    /**
     * 校验群存在且当前用户是群主，返回群实体
     */
    private ImGroup requireGroupOwner(String ownerUserId, String groupId) {
        ImGroup group = imGroupMapper.selectOne(
                new LambdaQueryWrapper<ImGroup>()
                        .eq(ImGroup::getGroupId, groupId)
                        .eq(ImGroup::getStatus, 1)
                        .last("LIMIT 1")
        );
        if (group == null) {
            throw new RuntimeException("群组不存在或已解散");
        }
        if (!ownerUserId.equals(group.getOwnerId()) && !isGroupAdmin(groupId, ownerUserId)) {
            throw new RuntimeException("只有群主或管理员可以操作");
        }
        return group;
    }

    /**
     * 是否本群管理员（memberRole：1群主/2管理员/3成员，契约见 GroupMemberRole）
     */
    private boolean isGroupAdmin(String groupId, String userId) {
        ImGroupMember member = imGroupMemberMapper.selectOne(
                new LambdaQueryWrapper<ImGroupMember>()
                        .eq(ImGroupMember::getGroupId, groupId)
                        .eq(ImGroupMember::getUserId, userId)
                        .eq(ImGroupMember::getMemberRole, 2)
                        .last("LIMIT 1")
        );
        return member != null;
    }

    /**
     * DTO 组装：批量补申请人昵称 + 群名
     */
    private List<GroupJoinRequestDTO> toDTOs(List<ImGroupJoinRequest> requests, Map<String, String> groupNames) {
        if (requests.isEmpty()) {
            return List.of();
        }
        List<String> userIds = requests.stream().map(ImGroupJoinRequest::getUserId).distinct().collect(Collectors.toList());
        Map<String, ImUserDO> userMap = userMapper.selectList(
                        new LambdaQueryWrapper<ImUserDO>().in(ImUserDO::getUserId, userIds))
                .stream().collect(Collectors.toMap(ImUserDO::getUserId, u -> u, (a, b) -> a));
        List<GroupJoinRequestDTO> result = new ArrayList<>();
        for (ImGroupJoinRequest request : requests) {
            GroupJoinRequestDTO dto = new GroupJoinRequestDTO();
            dto.setRequestId(request.getRequestId());
            dto.setGroupId(request.getGroupId());
            dto.setGroupName(groupNames.get(request.getGroupId()));
            dto.setUserId(request.getUserId());
            ImUserDO user = userMap.get(request.getUserId());
            if (user != null) {
                dto.setNickname(user.getUserFullName() != null && !user.getUserFullName().isEmpty()
                        ? user.getUserFullName() : user.getUserName());
            }
            dto.setMessage(request.getMessage());
            dto.setStatus(request.getStatus());
            dto.setCreateTime(request.getCreateTime());
            dto.setHandleTime(request.getHandleTime());
            result.add(dto);
        }
        return result;
    }

    /**
     * 实际落成员（原 joinGroup 逻辑）：已加入拒绝 / 软删复活 / 新插入，并同步成员数 + 缓存。
     * 供群主审批同意时复用。
     */
    public void addMemberToGroup(String groupId, String userId) {
        ImGroup group = imGroupMapper.selectOne(
                new LambdaQueryWrapper<ImGroup>()
                        .eq(ImGroup::getGroupId, groupId)
                        .eq(ImGroup::getStatus, 1)
        );
        if (group == null) {
            throw new RuntimeException("群组不存在或已解散");
        }

        ImGroupMember member = imGroupMemberMapper.selectOne(
                new LambdaQueryWrapper<ImGroupMember>()
                        .eq(ImGroupMember::getGroupId, groupId)
                        .eq(ImGroupMember::getUserId, userId)
        );
        if (member != null && member.getStatus() != null && member.getStatus() == 1) {
            throw new RuntimeException("你已加入该群");
        }

        long joinTime = System.currentTimeMillis();
        if (member == null) {
            if (group.getMaxMemberCount() != null && group.getCurrentCount() != null
                    && group.getCurrentCount() >= group.getMaxMemberCount()) {
                throw new RuntimeException("群成员数量已达上限");
            }
            ImGroupMember newMember = new ImGroupMember();
            newMember.setGroupId(groupId);
            newMember.setUserId(userId);
            newMember.setMemberRole(3);
            newMember.setJoinTime(joinTime);
            newMember.setJoinType(1); // 主动加入
            newMember.setStatus(1);
            newMember.setCreateTime(LocalDateTime.now());
            newMember.setUpdateTime(LocalDateTime.now());
            try {
                imGroupMemberMapper.insert(newMember);
            } catch (DuplicateKeyException e) {
                // 并发重复加入撞唯一键（若表有唯一键），按已加入幂等处理
                log.warn("[群广场] 并发重复加入（唯一键兜底） - groupId:{}, userId:{}", groupId, userId);
                return;
            }
            log.info("[群广场] 加入群成功（新成员） - groupId:{}, userId:{}", groupId, userId);
        } else if (member.getStatus() != null && member.getStatus() == 2) {
            // 曾退出（status=2）的成员重新加入：复活软删行
            member.setStatus(1);
            member.setMemberRole(3);
            member.setJoinTime(joinTime);
            member.setJoinType(1);
            member.setUpdateTime(LocalDateTime.now());
            imGroupMemberMapper.updateById(member);
            log.info("[群广场] 加入群成功（复活软删成员） - groupId:{}, userId:{}", groupId, userId);
        } else {
            // 已是在群成员（status=1）：重复加入幂等返回，不加 count
            log.info("[群广场] 重复加入已忽略（幂等） - groupId:{}, userId:{}", groupId, userId);
            return;
        }

        imGroupMapper.incrementCurrentCount(groupId, 1);

        try {
            userGroupCacheService.onBatchUserJoinGroup(List.of(userId), groupId);
            groupMembersCacheService.upsertMembers(groupId, Map.of(userId, 3));
        } catch (Exception e) {
            log.error("[群广场] 加入群后更新缓存失败（不影响入群结果） - groupId:{}, userId:{}", groupId, userId, e);
        }
    }
}
