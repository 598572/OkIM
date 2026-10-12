package com.xzll.console.group.controller;

import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.console.annotation.OperationLog;
import com.xzll.console.group.service.GroupAdminService;
import com.xzll.console.group.vo.GroupMemberVO;
import com.xzll.console.group.vo.GroupVO;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

/**
 * @Author: hzz
 * @Date: 2026/08/31
 * @Description: 群管理控制器
 */
@Slf4j
@RestController
@RequestMapping("/api/admin/group")
@CrossOrigin(origins = "*")
public class GroupAdminController {

    @Resource
    private GroupAdminService groupAdminService;

    /**
     * 分页查询群列表
     */
    @GetMapping("/page")
    public WebBaseResponse<Page<GroupVO>> pageGroups(@RequestParam(defaultValue = "1") Integer current,
                                                     @RequestParam(defaultValue = "10") Integer size,
                                                     @RequestParam(required = false) String keyword,
                                                     @RequestParam(required = false) Integer status) {
        try {
            Page<GroupVO> result = groupAdminService.pageGroups(current, size, keyword, status);
            return WebBaseResponse.returnResultSuccess(result);
        } catch (Exception e) {
            log.error("分页查询群列表失败", e);
            return WebBaseResponse.returnResultError("分页查询群列表失败");
        }
    }

    /**
     * 获取群详情
     */
    @GetMapping("/{groupId}")
    public WebBaseResponse<GroupVO> getGroupDetail(@PathVariable String groupId) {
        try {
            GroupVO group = groupAdminService.getGroupDetail(groupId);
            if (group == null) {
                return WebBaseResponse.returnResultError("群不存在");
            }
            return WebBaseResponse.returnResultSuccess(group);
        } catch (Exception e) {
            log.error("获取群详情失败: groupId={}", groupId, e);
            return WebBaseResponse.returnResultError("获取群详情失败");
        }
    }

    /**
     * 分页查询群成员（仅有效成员）
     */
    @GetMapping("/{groupId}/members")
    public WebBaseResponse<Page<GroupMemberVO>> pageGroupMembers(@PathVariable String groupId,
                                                                 @RequestParam(defaultValue = "1") Integer current,
                                                                 @RequestParam(defaultValue = "10") Integer size) {
        try {
            Page<GroupMemberVO> result = groupAdminService.pageGroupMembers(groupId, current, size);
            return WebBaseResponse.returnResultSuccess(result);
        } catch (Exception e) {
            log.error("分页查询群成员失败: groupId={}", groupId, e);
            return WebBaseResponse.returnResultError("分页查询群成员失败");
        }
    }

    /**
     * 解散群
     */
    @PostMapping("/dissolve/{groupId}")
    @OperationLog(operationType = "GROUP_DISSOLVE", targetType = "group", description = "解散群")
    public WebBaseResponse<String> dissolveGroup(@PathVariable String groupId,
                                                 @RequestParam(required = false) String reason,
                                                 @RequestHeader("X-Admin-Id") String adminId) {
        try {
            groupAdminService.dissolveGroup(groupId, reason, adminId);
            return WebBaseResponse.returnResultSuccess("群已解散");
        } catch (Exception e) {
            log.error("解散群失败: groupId={}", groupId, e);
            return WebBaseResponse.returnResultError("解散群失败");
        }
    }
}
