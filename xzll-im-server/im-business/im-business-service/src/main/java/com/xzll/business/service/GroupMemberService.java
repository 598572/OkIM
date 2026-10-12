package com.xzll.business.service;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026-02-05
 * @Description: 群成员服务接口
 */
public interface GroupMemberService {

    /**
     * 查询用户加入的所有群ID（只查询正常状态的群）
     *
     * @param userId 用户ID
     * @return 群ID列表
     */
    List<String> selectGroupIdsByUserId(String userId);

    /**
     * 查询用户加入的所有群（包含群信息）
     *
     * @param userId 用户ID
     * @return 群成员信息列表
     */
    List<com.xzll.business.entity.mysql.ImGroupMember> selectGroupsWithInfoByUserId(String userId);

    /**
     * 批量添加群成员（建群时使用）
     *
     * @param groupId   群ID
     * @param memberIds 成员ID列表
     * @param ownerId   群主ID（第一个成员，角色为群主）
     * @return 成功添加的成员数量
     */
    int batchAddGroupMembers(String groupId, List<String> memberIds, String ownerId);

    /**
     * 更新群成员角色（群主操作）
     *
     * @param groupId    群ID
     * @param userId     目标用户ID
     * @param role       新角色: owner/admin/member
     * @param operatorId 操作人ID（必须是群主）
     */
    void updateMemberRole(String groupId, String userId, String role, String operatorId);

    /**
     * 单人禁言/解禁（群主/管理员，仅普通成员；不能禁言自己/群主）
     *
     * @param groupId    群ID
     * @param userId     目标成员ID
     * @param muteFlag   0-解禁，1-禁言
     * @param operatorId 操作人ID（群主或管理员）
     */
    void muteMember(String groupId, String userId, Integer muteFlag, String operatorId);
}
