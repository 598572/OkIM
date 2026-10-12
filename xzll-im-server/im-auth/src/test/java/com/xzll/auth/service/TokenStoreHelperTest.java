package com.xzll.auth.service;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.redisson.api.RKeys;
import org.redisson.api.RSet;
import org.redisson.api.RedissonClient;
import org.redisson.api.options.KeysScanOptions;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.lenient;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.doReturn;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 回归测试（ch08 15 万连接组合轮，2026-09-18）：登录路径禁止扫描键空间。
 * <p>
 * 原实现：索引缺失时对 {@code userLogin:token:{userId}:*} 做全库 SCAN 回填——5 万新号首次登录
 * 每人一次全库 SCAN（28.5 万键 ×10~24ms），250/s 登录率把 Redis 单核打到 101%，tryLock 全线超时，
 * 登录雪崩（auth"系统繁忙/保存Token失败"，Redis 慢日志全为该 SCAN）。本测试钉死：索引缺失一律返回空、
 * 绝不触发 {@link RKeys} 扫描。
 */
@ExtendWith(MockitoExtension.class)
class TokenStoreHelperTest {

    private static final String USER = "152263595039";

    @Mock
    private RedissonClient redissonClient;

    private TokenStoreHelper helper() {
        return new TokenStoreHelper(redissonClient);
    }

    @SuppressWarnings("unchecked")
    private RSet<String> mockIndexSet(java.util.Set<String> members) throws Exception {
        RSet<String> set = mock(RSet.class);
        doReturn(members).when(set).readAll();
        when(redissonClient.<String>getSet(anyString())).thenReturn(set);
        return set;
    }

    @Test
    void indexMissingReturnsEmptyWithoutKeyspaceScan() throws Exception {
        mockIndexSet(java.util.Set.of());

        List<String> keys = helper().listTokenKeys(USER, null);

        assertTrue(keys.isEmpty(), "索引缺失必须返回空");
        // 核心断言：绝不触碰键空间扫描 API（旧实现正是在这里对全库 SCAN）
        verify(redissonClient, never()).getKeys();
    }

    @Test
    void indexHitFiltersByDeviceType() throws Exception {
        String k1 = TokenStoreHelper.buildTokenKey(USER, 1, "md5a");
        String k2 = TokenStoreHelper.buildTokenKey(USER, 2, "md5b");
        mockIndexSet(java.util.Set.of(k1, k2));

        List<String> android = helper().listTokenKeys(USER, 1);
        assertEquals(1, android.size());
        assertEquals(k1, android.get(0));

        List<String> all = helper().listTokenKeys(USER, null);
        assertEquals(2, all.size());
        verify(redissonClient, never()).getKeys();
    }

    @Test
    void indexReadFailureAlsoAvoidsKeyspaceScan() throws Exception {
        RSet<String> set = mock(RSet.class);
        when(set.readAll()).thenThrow(new RuntimeException("redis down"));
        lenient().when(redissonClient.<String>getSet(anyString())).thenReturn(set);

        List<String> keys = helper().listTokenKeys(USER, 1);

        assertTrue(keys.isEmpty(), "读索引异常时按空索引处理");
        verify(redissonClient, never()).getKeys();
    }

    @Test
    void scanApiIsNeverUsedEvenWithScanOptions() throws Exception {
        // 双保险：无论以何种形式（含 KeysScanOptions）调用扫描，都不允许发生
        mockIndexSet(java.util.Set.of());
        RKeys keys = mock(RKeys.class);
        lenient().when(redissonClient.getKeys()).thenReturn(keys);
        lenient().when(keys.getKeys(any(KeysScanOptions.class))).thenReturn(List.of());

        helper().listTokenKeys(USER, null);

        verify(keys, never()).getKeys(any(KeysScanOptions.class));
    }
}
