package com.xzll.business.service.impl;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.redisson.api.RMap;
import org.redisson.api.RedissonClient;
import org.redisson.client.codec.StringCodec;

import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.mockito.ArgumentMatchers.anyLong;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * feat-group-permissions 批次4：group:info:{groupId} 全员禁言缓存契约。
 */
@ExtendWith(MockitoExtension.class)
class GroupInfoCacheServiceImplTest {

    private static final String GROUP_ID = "g1";
    private static final String CACHE_KEY = "group:info:" + GROUP_ID;

    @Mock
    private RedissonClient redissonClient;
    @Mock
    private RMap<String, String> rMap;

    @InjectMocks
    private GroupInfoCacheServiceImpl service;

    @Test
    void upsertAllMuted_writesCorrectValue() {
        when(redissonClient.<String, String>getMap(eq(CACHE_KEY), eq(StringCodec.INSTANCE))).thenReturn(rMap);

        service.upsertAllMuted(GROUP_ID, 1);

        verify(rMap).put("allMuted", "1");
        verify(rMap).expire(anyLong(), eq(TimeUnit.SECONDS));
    }

    @Test
    void upsertAllMuted_nullOrZero_normalizesToZero() {
        when(redissonClient.<String, String>getMap(eq(CACHE_KEY), eq(StringCodec.INSTANCE))).thenReturn(rMap);

        service.upsertAllMuted(GROUP_ID, null);

        verify(rMap).put("allMuted", "0");
    }

    @Test
    void getAllMuted_returnsOneWhenEnabled() {
        when(redissonClient.<String, String>getMap(eq(CACHE_KEY), eq(StringCodec.INSTANCE))).thenReturn(rMap);
        when(rMap.get("allMuted")).thenReturn("1");

        assertEquals(1, service.getAllMuted(GROUP_ID));
    }

    @Test
    void getAllMuted_missingOrNull_returnsNull_failOpen() {
        when(redissonClient.<String, String>getMap(anyString(), eq(StringCodec.INSTANCE))).thenReturn(rMap);
        when(rMap.get("allMuted")).thenReturn(null);

        assertNull(service.getAllMuted(GROUP_ID));
    }
}
