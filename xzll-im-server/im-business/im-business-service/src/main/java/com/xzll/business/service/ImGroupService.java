package com.xzll.business.service;

import com.xzll.common.pojo.dto.GroupDTO;
import com.xzll.common.pojo.dto.GroupMemberDTO;
import com.xzll.common.pojo.request.AddGroupMemberAO;
import com.xzll.common.pojo.request.CreateGroupAO;
import com.xzll.common.pojo.request.RemoveGroupMemberAO;
import com.xzll.common.pojo.request.UpdateGroupAO;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026-02-05
 * @Description: 群组服务接口
 */
public interface ImGroupService {

    /**
     * 创建群组
     *
     * @param request 创建群组请求
     * @return 群组ID
     */
    String createGroup(CreateGroupAO request);

    /**
     * 添加群成员
     *
     * @param request 添加群成员请求
     * @return 成功添加的成员数量
     */
    int addGroupMembers(AddGroupMemberAO request);

    /**
     * 移除群成员（踢人）
     *
     * @param request 移除群成员请求
     * @return 成功移除的成员数量
     */
    int removeGroupMembers(RemoveGroupMemberAO request);

    /**
     * 查询群组成员列表
     *
     * @param groupId 群组ID
     * @return 群成员列表
     */
    List<GroupMemberDTO> getGroupMembers(String groupId);

    /**
     * 根据群组ID查询群组信息
     *
     * @param groupId 群组ID
     * @return 群组信息DTO
     */
    GroupDTO getGroupByGroupId(String groupId);

    /**
     * 判断用户是否为群内有效成员（status=1）。
     *
     * 用于群资料等敏感入口的成员校验：退出/被移除后不应再能打开群资料。
     *
     * @param groupId 群组ID
     * @param userId  用户ID
     * @return true-有效成员
     */
    boolean isActiveMember(String groupId, String userId);

    /**
     * 查询用户加入的所有群组
     *
     * @param userId 用户ID
     * @return 群组列表
     */
    List<GroupDTO> getGroupsByUserId(String userId);

    /**
     * 解散群组
     *
     * @param groupId 群组ID
     * @param operatorId 操作人ID（必须是群主）
     * @return true-成功，false-失败
     */
    boolean dissolveGroup(String groupId, String operatorId);

    /**
     * 退出群组
     *
     * @param groupId 群组ID
     * @param userId 用户ID
     * @return true-成功，false-失败
     */
    boolean quitGroup(String groupId, String userId);

    /**
     * 修改群资料（群名/头像/公告/描述），仅群主或管理员可操作，仅更新非 null 字段
     *
     * @param request 修改群资料请求（groupId + 可选字段 + operatorId）
     * @return true-成功，false-无权限或群不存在
     */
    boolean updateGroupInfo(UpdateGroupAO request);

    /**
     * 全员禁言开关（群主/管理员）
     *
     * @param groupId    群ID
     * @param allMuted   0-关闭，1-开启
     * @param operatorId 操作人ID
     * @return true-成功，false-无权限或群不存在
     */
    boolean muteAll(String groupId, Integer allMuted, String operatorId);

    /**
     * 转让群主（仅群主可发起，直接指定目标成员；事务三写 ownerId+双方 memberRole）
     *
     * @param request groupId, targetUserId, operatorId(必须是现任群主)
     * @return true-成功，false-无权限/目标不在群/转给自己
     */
    boolean transferOwner(com.xzll.common.pojo.request.TransferOwnerAO request);
}
