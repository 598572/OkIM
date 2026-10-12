package com.xzll.business.controller;

import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.pojo.dto.GroupDTO;
import com.xzll.common.pojo.dto.GroupMemberDTO;
import com.xzll.common.pojo.request.AddGroupMemberAO;
import com.xzll.common.pojo.request.CreateGroupAO;
import com.xzll.common.pojo.request.MuteAllAO;
import com.xzll.common.pojo.request.MuteMemberAO;
import com.xzll.common.pojo.request.RemoveGroupMemberAO;
import com.xzll.common.pojo.request.TransferOwnerAO;
import com.xzll.common.pojo.request.UpdateGroupAO;
import com.xzll.business.service.ImGroupService;
import com.xzll.business.service.GroupMemberService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

import java.util.List;
import java.util.Map;

/**
 * @Author: hzz
 * @Date: 2026-02-05
 * @Description: 群组管理接口
 */
@Slf4j
@RestController
@RequestMapping("/api/group")
@CrossOrigin
public class GroupController extends BaseController {

    @Resource
    private ImGroupService imGroupService;

    @Resource
    private GroupMemberService groupMemberService;

    /**
     * 创建群组
     *
     * @param request 创建群组请求
     * @return 群组ID
     */
    @PostMapping("/create")
    public WebBaseResponse<String> createGroup(@RequestBody CreateGroupAO request) {
        // 从token获取当前用户ID，防止IDOR越权
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        // 使用token中的用户ID作为ownerId，防止伪造
        request.setOwnerId(currentUserId);

        log.info("[创建群组] 收到创建群组请求 - groupName:{}, ownerId:{}",
                request.getGroupName(), request.getOwnerId());

        try {
            // 参数校验
            if (request.getGroupName() == null || request.getGroupName().trim().isEmpty()) {
                return WebBaseResponse.returnResultError("群名称不能为空");
            }

            // 创建群组
            String groupId = imGroupService.createGroup(request);

            log.info("[创建群组] 群组创建成功 - groupId:{}", groupId);
            return WebBaseResponse.returnResultSuccess( "响应成功", groupId);

        } catch (Exception e) {
            log.error("[创建群组] 创建群组失败", e);
            return WebBaseResponse.returnResultError("创建群组失败，请稍后重试");
        }
    }

    /**
     * 添加群成员
     *
     * @param request 添加群成员请求
     * @return 成功添加的成员数量
     */
    @PostMapping("/members/add")
    public WebBaseResponse<Integer> addGroupMembers(@RequestBody AddGroupMemberAO request) {
        // 从token获取当前用户ID，防止IDOR越权
        String operatorId = getCurrentUserIdWithValidation();
        if (operatorId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[添加群成员] 收到添加群成员请求 - groupId:{}, memberCount:{}, operatorId:{}",
                request.getGroupId(), request.getMemberIds() != null ? request.getMemberIds().size() : 0, operatorId);

        try {
            // 参数校验
            if (request.getGroupId() == null || request.getGroupId().trim().isEmpty()) {
                return WebBaseResponse.returnResultError("群组ID不能为空");
            }
            if (request.getMemberIds() == null || request.getMemberIds().isEmpty()) {
                return WebBaseResponse.returnResultError("成员ID列表不能为空");
            }
            // 防止将自己加入群（应由邀请流程处理）
            request.getMemberIds().remove(operatorId);
            request.setOperatorId(operatorId);

            // 添加群成员
            int count = imGroupService.addGroupMembers(request);

            log.info("[添加群成员] 添加群成员成功 - groupId:{}, count:{}", request.getGroupId(), count);
            return WebBaseResponse.returnResultSuccess(count);

        } catch (Exception e) {
            log.error("[添加群成员] 添加群成员失败", e);
            return WebBaseResponse.returnResultError("添加群成员失败，请稍后重试");
        }
    }

    /**
     * 查询群组信息
     *
     * @param groupId 群组ID
     * @return 群组信息
     */
    @GetMapping("/info/{groupId}")
    public WebBaseResponse<GroupDTO> getGroupInfo(@PathVariable String groupId) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        log.info("[查询群组] 收到查询群组请求 - groupId:{}, userId:{}", groupId, currentUserId);

        try {
            // 退出/被移除后不允许再打开群资料（对齐微信：只能看历史消息，不能看群设置）
            if (!imGroupService.isActiveMember(groupId, currentUserId)) {
                log.warn("[查询群组] 用户已不在群中，拒绝访问群资料 - groupId:{}, userId:{}",
                        groupId, currentUserId);
                return WebBaseResponse.returnResultError("您已不在该群中，无法查看群资料");
            }

            GroupDTO groupDTO = imGroupService.getGroupByGroupId(groupId);

            if (groupDTO == null) {
                return WebBaseResponse.returnResultError("群组不存在");
            }

            log.info("[查询群组] 查询群组成功 - groupId:{}", groupId);
            return WebBaseResponse.returnResultSuccess(groupDTO);

        } catch (Exception e) {
            log.error("[查询群组] 查询群组失败", e);
            return WebBaseResponse.returnResultError("查询群组失败，请稍后重试");
        }
    }

    /**
     * 查询当前用户加入的所有群组
     *
     * @return 群组列表
     */
    @GetMapping("/list")
    public WebBaseResponse<List<GroupDTO>> getUserGroups() {
        // 从token获取当前用户ID，防止IDOR越权
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        log.info("[查询用户群组] 收到查询用户群组请求 - userId:{}", userId);

        try {
            List<GroupDTO> groups = imGroupService.getGroupsByUserId(userId);

            log.info("[查询用户群组] 查询用户群组成功 - userId:{}, count:{}", userId, groups.size());
            return WebBaseResponse.returnResultSuccess(groups);

        } catch (Exception e) {
            log.error("[查询用户群组] 查询用户群组失败", e);
            return WebBaseResponse.returnResultError("查询用户群组失败，请稍后重试");
        }
    }

    /**
     * 解散群组
     *
     * @param groupId 群组ID
     * @return 是否成功
     */
    @DeleteMapping("/dissolve/{groupId}")
    public WebBaseResponse<Boolean> dissolveGroup(@PathVariable String groupId) {
        // 从token获取当前用户ID，防止IDOR越权
        String operatorId = getCurrentUserIdWithValidation();
        if (operatorId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        log.info("[解散群组] 收到解散群组请求 - groupId:{}, operatorId:{}", groupId, operatorId);

        try {
            boolean result = imGroupService.dissolveGroup(groupId, operatorId);

            if (result) {
                log.info("[解散群组] 解散群组成功 - groupId:{}", groupId);
                return WebBaseResponse.returnResultSuccess(true);
            } else {
                log.warn("[解散群组] 解散群组失败 - groupId:{}", groupId);
                return WebBaseResponse.returnResultError("解散群组失败");
            }

        } catch (Exception e) {
            log.error("[解散群组] 解散群组失败", e);
            return WebBaseResponse.returnResultError("解散群组失败，请稍后重试");
        }
    }

    /**
     * 退出群组
     *
     * @param groupId 群组ID
     * @return 是否成功
     */
    @DeleteMapping("/quit/{groupId}")
    public WebBaseResponse<Boolean> quitGroup(@PathVariable String groupId) {
        // 从token获取当前用户ID，防止IDOR越权
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        log.info("[退出群组] 收到退出群组请求 - groupId:{}, userId:{}", groupId, userId);

        try {
            boolean result = imGroupService.quitGroup(groupId, userId);

            if (result) {
                log.info("[退出群组] 退出群组成功 - groupId:{}, userId:{}", groupId, userId);
                return WebBaseResponse.returnResultSuccess(true);
            } else {
                log.warn("[退出群组] 退出群组失败 - groupId:{}, userId:{}", groupId, userId);
                return WebBaseResponse.returnResultError("退出群组失败");
            }

        } catch (Exception e) {
            log.error("[退出群组] 退出群组失败", e);
            return WebBaseResponse.returnResultError("退出群组失败，请稍后重试");
        }
    }

    /**
     * 移除群成员（踢人）
     *
     * @param request 移除群成员请求
     * @return 成功移除的成员数量
     */
    @PostMapping("/members/remove")
    public WebBaseResponse<Integer> removeGroupMembers(@RequestBody RemoveGroupMemberAO request) {
        // 从token获取当前用户ID作为operatorId，防止IDOR越权
        String operatorId = getCurrentUserIdWithValidation();
        if (operatorId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        request.setOperatorId(operatorId);

        log.info("[移除群成员] 收到移除群成员请求 - groupId:{}, memberCount:{}",
                request.getGroupId(), request.getMemberIds().size());

        try {
            // 参数校验
            if (request.getGroupId() == null || request.getGroupId().trim().isEmpty()) {
                return WebBaseResponse.returnResultError("群组ID不能为空");
            }
            if (request.getMemberIds() == null || request.getMemberIds().isEmpty()) {
                return WebBaseResponse.returnResultError("成员ID列表不能为空");
            }

            // 移除群成员
            int count = imGroupService.removeGroupMembers(request);

            log.info("[移除群成员] 移除群成员成功 - groupId:{}, count:{}", request.getGroupId(), count);
            return WebBaseResponse.returnResultSuccess(count);

        } catch (Exception e) {
            log.error("[移除群成员] 移除群成员失败", e);
            return WebBaseResponse.returnResultError("移除群成员失败，请稍后重试");
        }
    }

    /**
     * 查询群成员列表
     *
     * @param groupId 群组ID
     * @return 群成员列表
     */
    @GetMapping("/members/{groupId}")
    public WebBaseResponse<List<GroupMemberDTO>> getGroupMembers(@PathVariable String groupId) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        log.info("[查询群成员] 收到查询群成员请求 - groupId:{}, userId:{}", groupId, currentUserId);

        try {
            // 参数校验
            if (groupId == null || groupId.trim().isEmpty()) {
                return WebBaseResponse.returnResultError("群组ID不能为空");
            }

            // 查询群成员列表
            List<GroupMemberDTO> members = imGroupService.getGroupMembers(groupId);

            log.info("[查询群成员] 查询群成员成功 - groupId:{}, count:{}", groupId, members.size());
            return WebBaseResponse.returnResultSuccess(members);

        } catch (Exception e) {
            log.error("[查询群成员] 查询群成员失败", e);
            return WebBaseResponse.returnResultError("查询群成员失败，请稍后重试");
        }
    }

    /**
     * 更新群成员角色（群主操作：设置/取消管理员）
     *
     * @param request groupId, userId, role, operatorId
     */
    @PutMapping("/member/role")
    public WebBaseResponse<String> updateMemberRole(@RequestBody Map<String, String> request) {
        String groupId = request.get("groupId");
        String userId = request.get("userId");
        String role = request.get("role");
        // 从token获取当前用户ID作为operatorId，防止IDOR越权
        String operatorId = getCurrentUserIdWithValidation();
        if (operatorId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[更新群成员角色] groupId={}, userId={}, role={}, operatorId={}", groupId, userId, role, operatorId);

        try {
            if (groupId == null || userId == null || role == null || operatorId == null) {
                return WebBaseResponse.returnResultError("参数不完整");
            }
            if (!"admin".equals(role) && !"member".equals(role)) {
                return WebBaseResponse.returnResultError("无效的角色类型，仅支持 admin 或 member");
            }

            groupMemberService.updateMemberRole(groupId, userId, role, operatorId);

            log.info("[更新群成员角色] 成功 - groupId={}, userId={}, role={}", groupId, userId, role);
            return WebBaseResponse.returnResultSuccess("角色更新成功");
        } catch (Exception e) {
            log.error("[更新群成员角色] 失败", e);
            return WebBaseResponse.returnResultError("操作失败，请稍后重试");
        }
    }

    /**
     * 单人禁言/解禁（群主/管理员，仅普通成员；不能禁言自己/群主）
     *
     * @param request groupId, userId, muteFlag(0解禁/1禁言)，operatorId 由 token 派生
     */
    @PutMapping("/member/mute")
    public WebBaseResponse<String> muteMember(@RequestBody MuteMemberAO request) {
        String operatorId = getCurrentUserIdWithValidation();
        if (operatorId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        request.setOperatorId(operatorId);
        log.info("[单人禁言] groupId={}, userId={}, muteFlag={}, operatorId={}",
                request.getGroupId(), request.getUserId(), request.getMuteFlag(), operatorId);
        try {
            if (request.getGroupId() == null || request.getUserId() == null || request.getMuteFlag() == null) {
                return WebBaseResponse.returnResultError("参数不完整");
            }
            groupMemberService.muteMember(request.getGroupId(), request.getUserId(), request.getMuteFlag(), operatorId);
            return WebBaseResponse.returnResultSuccess("操作成功");
        } catch (Exception e) {
            log.error("[单人禁言] 失败", e);
            return WebBaseResponse.returnResultError(e.getMessage() != null ? e.getMessage() : "操作失败");
        }
    }

    /**
     * 全员禁言开关（群主/管理员）
     *
     * @param request groupId, allMuted(0关/1开)，operatorId 由 token 派生
     */
    @PutMapping("/mute-all")
    public WebBaseResponse<String> muteAll(@RequestBody MuteAllAO request) {
        String operatorId = getCurrentUserIdWithValidation();
        if (operatorId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        request.setOperatorId(operatorId);
        log.info("[全员禁言] groupId={}, allMuted={}, operatorId={}",
                request.getGroupId(), request.getAllMuted(), operatorId);
        try {
            if (request.getGroupId() == null || request.getAllMuted() == null) {
                return WebBaseResponse.returnResultError("参数不完整");
            }
            boolean ok = imGroupService.muteAll(request.getGroupId(), request.getAllMuted(), operatorId);
            return ok ? WebBaseResponse.returnResultSuccess("操作成功")
                      : WebBaseResponse.returnResultError("操作失败（群不存在或无权限）");
        } catch (Exception e) {
            log.error("[全员禁言] 失败", e);
            return WebBaseResponse.returnResultError("操作失败，请稍后重试");
        }
    }

    /**
     * 转让群主（仅群主，直接指定目标成员）
     *
     * @param request groupId, targetUserId，operatorId 由 token 派生
     */
    @PutMapping("/transfer")
    public WebBaseResponse<String> transferOwner(@RequestBody TransferOwnerAO request) {
        String operatorId = getCurrentUserIdWithValidation();
        if (operatorId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        request.setOperatorId(operatorId);
        log.info("[转让群主] groupId={}, targetUserId={}, operatorId={}",
                request.getGroupId(), request.getTargetUserId(), operatorId);
        try {
            if (request.getGroupId() == null || request.getTargetUserId() == null) {
                return WebBaseResponse.returnResultError("参数不完整");
            }
            boolean ok = imGroupService.transferOwner(request);
            return ok ? WebBaseResponse.returnResultSuccess("转让成功")
                      : WebBaseResponse.returnResultError("转让失败（无权限/目标不在群/转给自己）");
        } catch (Exception e) {
            log.error("[转让群主] 失败", e);
            return WebBaseResponse.returnResultError("转让失败，请稍后重试");
        }
    }

    /**
     * 修改群资料（群名/头像/公告/描述），仅群主或管理员可操作
     *
     * @param request 修改群资料请求
     * @return 是否成功
     */
    @PutMapping("/update")
    public WebBaseResponse<Boolean> updateGroup(@RequestBody UpdateGroupAO request) {
        // 从token获取当前用户ID作为operatorId，防止IDOR越权
        String operatorId = getCurrentUserIdWithValidation();
        if (operatorId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        request.setOperatorId(operatorId);

        log.info("[修改群资料] 收到请求 - groupId:{}, operatorId:{}", request.getGroupId(), operatorId);

        try {
            if (request.getGroupId() == null || request.getGroupId().trim().isEmpty()) {
                return WebBaseResponse.returnResultError("群组ID不能为空");
            }

            boolean result = imGroupService.updateGroupInfo(request);

            if (result) {
                log.info("[修改群资料] 成功 - groupId:{}", request.getGroupId());
                return WebBaseResponse.returnResultSuccess(true);
            }
            log.warn("[修改群资料] 失败 - groupId:{}, operatorId:{}", request.getGroupId(), operatorId);
            return WebBaseResponse.returnResultError("修改群资料失败（群不存在或无权限）");

        } catch (Exception e) {
            log.error("[修改群资料] 失败", e);
            return WebBaseResponse.returnResultError("修改群资料失败，请稍后重试");
        }
    }
}
