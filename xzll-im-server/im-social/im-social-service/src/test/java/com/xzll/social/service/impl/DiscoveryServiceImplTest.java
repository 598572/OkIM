package com.xzll.social.service.impl;

import com.baomidou.mybatisplus.core.MybatisConfiguration;
import com.baomidou.mybatisplus.core.metadata.TableInfoHelper;
import com.xzll.common.pojo.entity.ImUserDO;
import com.xzll.social.entity.mysql.UserProfileExt;
import com.xzll.social.mapper.ImUserMapper;
import com.xzll.social.mapper.UserProfileExtMapper;
import com.xzll.social.service.SocialCacheService;
import org.apache.ibatis.builder.MapperBuilderAssistant;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyDouble;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.Mockito.when;

/**
 * DiscoveryServiceImpl 附近的人单测（ch7 走查 6 轮回归）：
 *
 * 覆盖：GEO 查询结果按 last_active_at 过滤「超过 24h 未上报位置」的过期档案
 *       （微信式位置档案 TTL：昨天上报的人今天不该再出现在附近列表），
 *       活跃窗口内的成员全部保留（防过度过滤）。
 */
@ExtendWith(MockitoExtension.class)
class DiscoveryServiceImplTest {

    @Mock
    private UserProfileExtMapper userProfileExtMapper;

    @Mock
    private SocialCacheService socialCacheService;

    @Mock
    private ImUserMapper imUserMapper;

    @BeforeAll
    static void initMybatisPlusTableInfo() {
        // 无 Spring 上下文下初始化实体元数据，供 fillUserProfile 的
        // Wrappers.lambdaQuery(ImUserDO.class) 解析列名
        TableInfoHelper.initTableInfo(new MapperBuilderAssistant(new MybatisConfiguration(), ""), UserProfileExt.class);
        TableInfoHelper.initTableInfo(new MapperBuilderAssistant(new MybatisConfiguration(), ""), ImUserDO.class);
    }

    @InjectMocks
    private DiscoveryServiceImpl service;

    private UserProfileExt profileExt(long userId, LocalDateTime lastActiveAt) {
        UserProfileExt u = new UserProfileExt();
        u.setUserId(userId);
        u.setLastActiveAt(lastActiveAt);
        u.setLongitude(new java.math.BigDecimal("116.397128"));
        u.setLatitude(new java.math.BigDecimal("39.916527"));
        return u;
    }

    @Test
    void getNearbyUsers_geoFiltersMembersInactiveOver24h() {
        Map<String, Double> nearby = new HashMap<>();
        nearby.put("1001", 1.2);
        nearby.put("1002", 3.4);
        when(socialCacheService.getNearbyUserIds(anyDouble(), anyDouble(), anyDouble(), anyInt()))
                .thenReturn(nearby);
        UserProfileExt fresh = profileExt(1001L, LocalDateTime.now().minusHours(1));
        UserProfileExt stale = profileExt(1002L, LocalDateTime.now().minusDays(2));
        when(userProfileExtMapper.selectBatchIds(any())).thenReturn(new ArrayList<>(List.of(fresh, stale)));
        when(imUserMapper.selectList(any())).thenReturn(List.of());

        List<UserProfileExt> result = service.getNearbyUsers("1003", 116.397128, 39.916527, 10, 1, 20);

        assertEquals(1, result.size(), "超过 24h 未上报位置的成员应从附近列表消失");
        assertEquals(1001L, result.get(0).getUserId());
    }

    @Test
    void getNearbyUsers_keepsAllRecentlyActiveMembers() {
        Map<String, Double> nearby = new HashMap<>();
        nearby.put("1001", 1.2);
        nearby.put("1002", 3.4);
        when(socialCacheService.getNearbyUserIds(anyDouble(), anyDouble(), anyDouble(), anyInt()))
                .thenReturn(nearby);
        UserProfileExt a = profileExt(1001L, LocalDateTime.now().minusMinutes(5));
        UserProfileExt b = profileExt(1002L, LocalDateTime.now().minusHours(20));
        when(userProfileExtMapper.selectBatchIds(any())).thenReturn(new ArrayList<>(List.of(a, b)));
        when(imUserMapper.selectList(any())).thenReturn(List.of());

        List<UserProfileExt> result = service.getNearbyUsers("1003", 116.397128, 39.916527, 10, 1, 20);

        assertEquals(2, result.size(), "24h 活跃窗口内的成员应全部保留");
    }
}
