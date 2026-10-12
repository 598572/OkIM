package com.xzll.business.service.impl;

import com.xzll.business.service.GroupInfoCacheService;
import com.xzll.common.constant.ImConstant;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.redisson.api.RMap;
import org.redisson.api.RedissonClient;
import org.redisson.client.codec.StringCodec;
import org.springframework.stereotype.Service;

import java.util.concurrent.TimeUnit;

/**
 * 群信息缓存服务实现（feat-group-permissions 批次4）。
 *
 * 维护 Redis Hash：group:info:{groupId}（field allMuted）。读取 fail-open（未命中返回 null）。
 */
@Slf4j
@Service
public class GroupInfoCacheServiceImpl implements GroupInfoCacheService {

    private static final int CACHE_TTL_SECONDS = 86400;
    private static final String FIELD_ALL_MUTED = "allMuted";

    @Resource
    private RedissonClient redissonClient;

    private RMap<String, String> getInfoMap(String groupId) {
        return redissonClient.getMap(
                ImConstant.RedisKeyConstant.GROUP_INFO_PREFIX + groupId, StringCodec.INSTANCE);
    }

    @Override
    public void upsertAllMuted(String groupId, Integer allMuted) {
        try {
            RMap<String, String> map = getInfoMap(groupId);
            map.put(FIELD_ALL_MUTED, allMuted != null && allMuted == 1 ? "1" : "0");
            map.expire(CACHE_TTL_SECONDS, TimeUnit.SECONDS);
            log.info("【群信息缓存】写入全员禁言 - groupId:{}, allMuted:{}", groupId, allMuted);
        } catch (Exception e) {
            log.error("【群信息缓存】写入全员禁言失败 - groupId:{}", groupId, e);
        }
    }

    @Override
    public Integer getAllMuted(String groupId) {
        try {
            String val = getInfoMap(groupId).get(FIELD_ALL_MUTED);
            if (val == null) {
                return null; // 缓存未命中 → fail-open
            }
            return "1".equals(val) ? 1 : 0;
        } catch (Exception e) {
            log.warn("【群信息缓存】读取全员禁言异常，fail-open - groupId:{}", groupId);
            return null;
        }
    }
}
