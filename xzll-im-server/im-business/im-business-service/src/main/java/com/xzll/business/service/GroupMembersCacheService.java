package com.xzll.business.service;

import java.util.List;
import java.util.Map;

/**
 * 群成员角色缓存管理服务（feat-group-permissions 1.1 地基）。
 *
 * 维护 Redis Hash：group:members:{groupId}，field=userId，value=角色串
 * （owner/admin/member，见 {@link com.xzll.common.constant.GroupMemberRole}）。
 *
 * 这是 {@link com.xzll.business.service.UserGroupCacheService} 的对偶：
 * - UserGroupCacheService 维护 user:groups:{userId}（某用户加入了哪些群）→ 用于「是否在群」校验
 * - 本服务维护 group:members:{groupId}（某群有哪些成员及其角色）→ 用于「角色」校验
 *
 * 写入方：im-business（群成员变更时同步刷新）；读取方：im-connect
 * （GroupMsgWithdrawProtoStrategyImpl.getGroupRole）。缓存未写入是管理员/群主撤回他人
 * 恒失败 bug 的根因，故所有群成员变更点都必须经本服务刷新缓存。
 */
public interface GroupMembersCacheService {

    /**
     * 写入/更新单个成员角色缓存（默认未禁言 muteFlag=0）。
     *
     * @param groupId    群ID
     * @param userId     成员ID
     * @param memberRole 成员角色：1-群主，2-管理员，3-普通成员
     */
    void upsertMember(String groupId, String userId, Integer memberRole);

    /**
     * 写入/更新单个成员角色+禁言缓存（value 格式 "role:muteFlag"，批次3 启用）。
     *
     * @param memberRole 成员角色：1/2/3
     * @param muteFlag   禁言标识：0-未禁言，1-已禁言
     */
    void upsertMember(String groupId, String userId, Integer memberRole, Integer muteFlag);

    /**
     * 批量写入/更新成员角色缓存（建群、批量加成员时使用）。
     *
     * @param groupId      群ID
     * @param userIdToRole 成员ID → memberRole(1/2/3) 映射
     */
    void upsertMembers(String groupId, Map<String, Integer> userIdToRole);

    /**
     * 从缓存移除成员（踢人、退群时使用）。
     *
     * @param groupId 群ID
     * @param userIds 要移除的成员ID列表
     */
    void removeMembers(String groupId, List<String> userIds);

    /**
     * 清除整群成员缓存（解散群时使用）。
     *
     * @param groupId 群ID
     */
    void dissolveGroup(String groupId);
}
