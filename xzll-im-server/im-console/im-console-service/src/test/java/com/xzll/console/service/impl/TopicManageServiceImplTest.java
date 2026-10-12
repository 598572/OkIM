package com.xzll.console.service.impl;

import com.baomidou.mybatisplus.core.MybatisConfiguration;
import com.baomidou.mybatisplus.core.conditions.AbstractWrapper;
import com.baomidou.mybatisplus.core.conditions.Wrapper;
import com.baomidou.mybatisplus.core.metadata.TableInfoHelper;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.xzll.console.entity.SocialTopicDO;
import com.xzll.console.mapper.SocialTopicMapper;
import com.xzll.console.vo.SocialTopicVO;
import org.apache.ibatis.builder.MapperBuilderAssistant;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.time.LocalDateTime;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 话题管理服务单测：
 * status 映射纯函数 + 分页/详情/上下架（Mockito mock mapper，无 Spring 上下文）
 */
@ExtendWith(MockitoExtension.class)
class TopicManageServiceImplTest {

    @Mock
    private SocialTopicMapper socialTopicMapper;

    @InjectMocks
    private TopicManageServiceImpl topicManageService;

    @BeforeAll
    static void initMybatisPlusTableInfo() {
        // 无 Spring 上下文下初始化实体元数据，供 LambdaQueryWrapper/LambdaUpdateWrapper 解析列名
        TableInfoHelper.initTableInfo(new MapperBuilderAssistant(new MybatisConfiguration(), ""), SocialTopicDO.class);
    }

    // ==================== status 映射纯函数 ====================

    @Test
    void statusDescMapsKnownStatuses() {
        assertEquals("下架", TopicManageServiceImpl.statusDesc(0));
        assertEquals("上架", TopicManageServiceImpl.statusDesc(1));
    }

    @Test
    void statusDescMapsNullAndUnknown() {
        assertEquals("未知", TopicManageServiceImpl.statusDesc(null));
        assertEquals("未知", TopicManageServiceImpl.statusDesc(2));
        assertEquals("未知", TopicManageServiceImpl.statusDesc(-1));
    }

    // ==================== 分页 ====================

    @Test
    void pageTopicsConvertsVoWithStatusDesc() {
        Page<SocialTopicDO> dbPage = new Page<>(1, 10);
        dbPage.setTotal(2);
        dbPage.setRecords(List.of(topic(1L, "健康", 1), topic(2L, "运动", 0)));

        when(socialTopicMapper.selectPage(any(), any())).thenReturn(dbPage);

        Page<SocialTopicVO> result = topicManageService.pageTopics(1, 10, null, null);

        assertEquals(2, result.getTotal());
        assertEquals(2, result.getRecords().size());
        assertEquals("上架", result.getRecords().get(0).getStatusDesc());
        assertEquals("下架", result.getRecords().get(1).getStatusDesc());
    }

    @Test
    void pageTopicsBuildsKeywordLikeAndStatusEq() {
        when(socialTopicMapper.selectPage(any(), any())).thenReturn(new Page<SocialTopicDO>(1, 10));

        topicManageService.pageTopics(1, 10, "健", 0);

        ArgumentCaptor<Wrapper<SocialTopicDO>> captor = ArgumentCaptor.forClass(Wrapper.class);
        verify(socialTopicMapper).selectPage(any(), captor.capture());
        String sql = captor.getValue().getSqlSegment();
        assertTrue(sql.contains("title"), "SQL 应含 title 模糊条件: " + sql);
        assertTrue(sql.contains("status"), "SQL 应含 status 条件: " + sql);
    }

    @Test
    void pageTopicsWithoutFilterBuildsOnlyOrderBy() {
        when(socialTopicMapper.selectPage(any(), any())).thenReturn(new Page<SocialTopicDO>(1, 10));

        topicManageService.pageTopics(1, 10, null, null);

        ArgumentCaptor<Wrapper<SocialTopicDO>> captor = ArgumentCaptor.forClass(Wrapper.class);
        verify(socialTopicMapper).selectPage(any(), captor.capture());
        String sql = captor.getValue().getSqlSegment();
        assertFalse(sql.contains("status"), "status 为空不应拼条件: " + sql);
        assertFalse(sql.contains("title"), "keyword 为空不应拼条件: " + sql);
    }

    // ==================== 详情 ====================

    @Test
    void getTopicDetailReturnsVoWhenExists() {
        when(socialTopicMapper.selectById(1L)).thenReturn(topic(1L, "健康", 1));

        SocialTopicVO vo = topicManageService.getTopicDetail(1L);

        assertNotNull(vo);
        assertEquals("健康", vo.getTitle());
        assertEquals("上架", vo.getStatusDesc());
    }

    @Test
    void getTopicDetailThrowsWhenNotExists() {
        when(socialTopicMapper.selectById(99L)).thenReturn(null);

        RuntimeException e = assertThrows(RuntimeException.class, () -> topicManageService.getTopicDetail(99L));
        assertEquals("话题不存在", e.getMessage());
    }

    // ==================== 上下架 ====================

    @Test
    void updateTopicStatusSetsStatus() {
        when(socialTopicMapper.selectById(1L)).thenReturn(topic(1L, "健康", 1));

        topicManageService.updateTopicStatus(1L, 0, "admin-1");

        ArgumentCaptor<Wrapper<SocialTopicDO>> captor = ArgumentCaptor.forClass(Wrapper.class);
        verify(socialTopicMapper).update(isNull(), captor.capture());
        String sqlSet = captor.getValue().getSqlSet();
        assertTrue(sqlSet.contains("status"), "SET 应含 status: " + sqlSet);
        // MyBatis-Plus 将 set 值参数化为 MPGENVALn 占位，实际值在 paramNameValuePairs 中
        AbstractWrapper<?, ?, ?> updateWrapper = (AbstractWrapper<?, ?, ?>) captor.getValue();
        assertTrue(updateWrapper.getParamNameValuePairs().containsValue(0),
                "SET 应置为下架 0: " + updateWrapper.getParamNameValuePairs());

    }

    @Test
    void updateTopicStatusThrowsWhenTopicNotExists() {
        when(socialTopicMapper.selectById(99L)).thenReturn(null);

        RuntimeException e = assertThrows(RuntimeException.class,
                () -> topicManageService.updateTopicStatus(99L, 1, "admin-1"));
        assertEquals("话题不存在", e.getMessage());
        verify(socialTopicMapper, never()).update(any(), any());
    }

    @Test
    void updateTopicStatusRejectsIllegalStatus() {
        assertThrows(RuntimeException.class, () -> topicManageService.updateTopicStatus(1L, 2, "admin-1"));
        assertThrows(RuntimeException.class, () -> topicManageService.updateTopicStatus(1L, null, "admin-1"));
        verify(socialTopicMapper, never()).selectById(any());
        verify(socialTopicMapper, never()).update(any(), any());
    }

    private SocialTopicDO topic(Long id, String title, Integer status) {
        SocialTopicDO t = new SocialTopicDO();
        t.setId(id);
        t.setTitle(title);
        t.setStatus(status);
        t.setCreatedAt(LocalDateTime.now());
        return t;
    }
}
