package com.xzll.console.group.service;

import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.xzll.console.group.vo.GroupMemberVO;
import com.xzll.console.group.vo.GroupVO;

/**
 * @Author: hzz
 * @Date: 2026/08/31
 * @Description: 群管理服务接口
 */
public interface GroupAdminService {

    /**
     * 分页查询群列表
     *
     * @param current 页码
     * @param size    每页数量
     * @param keyword 关键词（群ID/群名称模糊）
     * @param status  群状态（空=全部）
     * @return 群列表
     */
    Page<GroupVO> pageGroups(Integer current, Integer size, String keyword, Integer status);

    /**
     * 查询群详情
     *
     * @param groupId 群ID
     * @return 群详情，不存在返回 null
     */
    GroupVO getGroupDetail(String groupId);

    /**
     * 分页查询群成员（仅活跃成员 status=1）
     *
     * @param groupId 群ID
     * @param current 页码
     * @param size    每页数量
     * @return 群成员列表
     */
    Page<GroupMemberVO> pageGroupMembers(String groupId, Integer current, Integer size);

    /**
     * 解散群
     *
     * @param groupId 群ID
     * @param reason  解散原因
     * @param adminId 操作管理员ID（由服务端认证上下文覆盖）
     * @throws RuntimeException 群不存在或已解散
     */
    void dissolveGroup(String groupId, String reason, String adminId);
}
