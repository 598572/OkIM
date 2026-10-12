package com.xzll.business.service.impl;

import com.xzll.business.service.GroupMembersCacheService;
import com.xzll.common.constant.GroupMemberRole;
import com.xzll.common.constant.ImConstant;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.redisson.api.RMap;
import org.redisson.api.RedissonClient;
import org.redisson.client.codec.StringCodec;
import org.springframework.stereotype.Service;

import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;

/**
 * 群成员角色缓存管理服务实现（feat-group-permissions 1.1 地基）。
 *
 * 维护 Redis Hash：group:members:{groupId}（field=userId，value=角色串）。
 * 缓存写入失败仅记日志、不中断业务主流程（同 UserGroupCacheServiceImpl 的容错策略）。
 */
@Slf4j
@Service
public class GroupMembersCacheServiceImpl implements GroupMembersCacheService {

    /**
     * 缓存过期时间（24小时），与 UserGroupCacheService 保持一致。
     */
    private static final int CACHE_TTL_SECONDS = 86400;

    @Resource
    private RedissonClient redissonClient;

    private RMap<String, String> getMembersMap(String groupId) {
        return redissonClient.getMap(
                ImConstant.RedisKeyConstant.GROUP_MEMBERS_PREFIX + groupId, StringCodec.INSTANCE);
    }

    @Override
    public void upsertMember(String groupId, String userId, Integer memberRole) {
        upsertMember(groupId, userId, memberRole, 0);
    }

    @Override
    public void upsertMember(String groupId, String userId, Integer memberRole, Integer muteFlag) {
        try {
            RMap<String, String> map = getMembersMap(groupId);
            map.put(userId, GroupMemberRole.toCacheValue(memberRole, muteFlag));
            map.expire(CACHE_TTL_SECONDS, TimeUnit.SECONDS);
            log.debug("【群成员角色缓存】写入成员 - groupId:{}, userId:{}, value:{}",
                    groupId, userId, GroupMemberRole.toCacheValue(memberRole, muteFlag));
        } catch (Exception e) {
            log.error("【群成员角色缓存】写入成员失败 - groupId:{}, userId:{}", groupId, userId, e);
        }
    }

    @Override
    public void upsertMembers(String groupId, Map<String, Integer> userIdToRole) {
        if (userIdToRole == null || userIdToRole.isEmpty()) {
            log.warn("【群成员角色缓存】批量写入 - 映射为空，跳过 - groupId:{}", groupId);
            return;
        }
        try {
            Map<String, String> converted = new HashMap<>(userIdToRole.size());
            for (Map.Entry<String, Integer> entry : userIdToRole.entrySet()) {
                converted.put(entry.getKey(), GroupMemberRole.toCacheValue(entry.getValue(), 0));
            }
            RMap<String, String> map = getMembersMap(groupId);
            map.putAll(converted);
            map.expire(CACHE_TTL_SECONDS, TimeUnit.SECONDS);
            log.debug("【群成员角色缓存】批量写入成员 - groupId:{}, count:{}", groupId, converted.size());
        } catch (Exception e) {
            log.error("【群成员角色缓存】批量写入失败 - groupId:{}", groupId, e);
        }
    }

    @Override
    public void removeMembers(String groupId, List<String> userIds) {
        if (userIds == null || userIds.isEmpty()) {
            return;
        }
        try {
            getMembersMap(groupId).fastRemove(userIds.toArray(new String[0]));
            log.debug("【群成员角色缓存】移除成员 - groupId:{}, count:{}", groupId, userIds.size());
        } catch (Exception e) {
            log.error("【群成员角色缓存】移除成员失败 - groupId:{}", groupId, e);
        }
    }

    @Override
    public void dissolveGroup(String groupId) {
        try {
            getMembersMap(groupId).delete();
            log.debug("【群成员角色缓存】清除整群缓存 - groupId:{}", groupId);
        } catch (Exception e) {
            log.error("【群成员角色缓存】清除整群缓存失败 - groupId:{}", groupId, e);
        }
    }
}
