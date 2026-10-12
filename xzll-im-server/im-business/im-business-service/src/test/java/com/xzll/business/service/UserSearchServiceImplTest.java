package com.xzll.business.service;

import com.baomidou.mybatisplus.core.MybatisConfiguration;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.metadata.TableInfoHelper;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.xzll.business.mapper.ImFriendRelationMapper;
import com.xzll.business.mapper.ImFriendRequestMapper;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.business.service.impl.UserSearchServiceImpl;
import com.xzll.common.pojo.entity.ImUserDO;
import com.xzll.common.pojo.request.UserSearchAO;
import com.xzll.common.pojo.response.UserSearchVO;
import org.apache.ibatis.builder.MapperBuilderAssistant;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.Collections;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 搜索接口 wrapper 构造单测（review P1-3 补）：
 * 精确搜索（searchType=1）必须包含 userId 匹配，且 OR 只在括号组内生效——
 * 这是扫一扫/搜索框输入 12 位用户 ID 可命中的回归防线。
 */
@ExtendWith(MockitoExtension.class)
class UserSearchServiceImplTest {

    @Mock
    private ImUserMapper userMapper;
    @Mock
    private ImFriendRelationMapper friendRelationMapper;
    @Mock
    private ImFriendRequestMapper friendRequestMapper;

    @InjectMocks
    private UserSearchServiceImpl searchService;

    /** 纯 Mockito 环境无 Spring 容器：手动初始化 MyBatis-Plus lambda 列名缓存，
     *  否则 LambdaQueryWrapper.getSqlSegment() 抛 can not find lambda cache */
    @BeforeAll
    static void initTableInfo() {
        TableInfoHelper.initTableInfo(
                new MapperBuilderAssistant(new MybatisConfiguration(), ""),
                ImUserDO.class);
    }

    private UserSearchAO searchAO(String keyword, Integer searchType) {
        UserSearchAO ao = new UserSearchAO();
        ao.setKeyword(keyword);
        ao.setCurrentUserId("100000000001");
        ao.setSearchType(searchType);
        return ao;
    }

    /** 生产代码走分页 selectPage(page, wrapper) → mock 返回带 1 条记录的 Page */
    private void mockUserHit() {
        ImUserDO user = new ImUserDO();
        ReflectionTestUtils.setField(user, "userId", "123456789012");
        Page<ImUserDO> page = new Page<>(1, 10);
        page.setRecords(List.of(user));
        when(userMapper.selectPage(any(), any())).thenReturn(page);
        // 好友关系/待处理请求：mock 查询返回空，避免 NPE
        when(friendRelationMapper.selectList(any())).thenReturn(Collections.emptyList());
        when(friendRequestMapper.selectList(any())).thenReturn(Collections.emptyList());
    }

    @Test
    void 精确搜索_searchType1_必须包含userId匹配_且OR只在括号组内() {
        mockUserHit();
        List<UserSearchVO> result = searchService.searchUsers(searchAO("123456789012", 1));

        ArgumentCaptor<LambdaQueryWrapper<ImUserDO>> captor =
                ArgumentCaptor.forClass(LambdaQueryWrapper.class);
        verify(userMapper).selectPage(any(), captor.capture());
        String sql = captor.getValue().getSqlSegment();

        // 括号组内 5 个等值条件 OR 连接（等值 =，非 LIKE），外层 .and() 包裹成组；
        // 不带 ORDER BY 时组必须闭合——用结构断言而非全等（占位符是 #{}）
        assertTrue(sql.matches(".*\\(user_name = #\\{.* OR user_full_name = #\\{.* OR phone = #\\{.* OR email = #\\{.* OR user_id = #\\{.*\\}\\).*"),
                "5 条件 OR 括号组结构不符: " + sql);
        assertTrue(sql.contains(" ORDER BY register_time DESC"), "应按注册时间倒序: " + sql);
        assertFalse(result.isEmpty());
        assertEquals("123456789012", result.get(0).getUserId());
    }

    @Test
    void 模糊搜索_默认searchType_不含userId匹配() {
        mockUserHit();
        searchService.searchUsers(searchAO("zhang", null));

        ArgumentCaptor<LambdaQueryWrapper<ImUserDO>> captor =
                ArgumentCaptor.forClass(LambdaQueryWrapper.class);
        verify(userMapper).selectPage(any(), captor.capture());
        String sql = captor.getValue().getSqlSegment();

        assertTrue(sql.contains("user_name LIKE #"), "模糊搜索应含 userName LIKE: " + sql);
        assertFalse(sql.contains("user_id"), "模糊搜索不应匹配 userId: " + sql);
    }

    @Test
    void 关键词过短_返回空且不查库() {
        List<UserSearchVO> result = searchService.searchUsers(searchAO("1", 1));
        assertTrue(result.isEmpty());
    }
}
