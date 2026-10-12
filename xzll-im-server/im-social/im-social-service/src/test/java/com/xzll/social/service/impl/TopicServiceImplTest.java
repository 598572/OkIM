package com.xzll.social.service.impl;

import com.baomidou.mybatisplus.core.MybatisConfiguration;
import com.baomidou.mybatisplus.core.conditions.Wrapper;
import com.baomidou.mybatisplus.core.metadata.TableInfoHelper;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.xzll.social.entity.mysql.SocialTopic;
import com.xzll.social.mapper.SocialTopicMapper;
import org.apache.ibatis.builder.MapperBuilderAssistant;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 话题服务单测：/list /hot /search 查询必须只返回上架（status=1）话题
 */
@ExtendWith(MockitoExtension.class)
class TopicServiceImplTest {

    @Mock
    private SocialTopicMapper socialTopicMapper;

    @InjectMocks
    private TopicServiceImpl topicService;

    @BeforeAll
    static void initMybatisPlusTableInfo() {
        // 无 Spring 上下文下初始化实体元数据，供 LambdaQueryWrapper 解析列名
        TableInfoHelper.initTableInfo(new MapperBuilderAssistant(new MybatisConfiguration(), ""), SocialTopic.class);
    }

    @Test
    void getTopicByIdFiltersStatusEqOne() {
        when(socialTopicMapper.selectOne(any())).thenReturn(null);

        topicService.getTopicById("101");

        ArgumentCaptor<Wrapper<SocialTopic>> captor = ArgumentCaptor.forClass(Wrapper.class);
        verify(socialTopicMapper).selectOne(captor.capture());
        String sql = captor.getValue().getSqlSegment();
        assertTrue(sql.contains("id"), "话题详情 SQL 应含 id 条件: " + sql);
        assertTrue(sql.contains("status"), "话题详情 SQL 应含 status=1 过滤: " + sql);
    }

    @Test
    void getHotTopicsFiltersStatusEqOne() {
        Page<SocialTopic> page = new Page<>(1, 20);
        page.setRecords(List.of());
        when(socialTopicMapper.selectPage(any(), any())).thenReturn(page);

        topicService.getHotTopics(1, 20);

        ArgumentCaptor<Wrapper<SocialTopic>> captor = ArgumentCaptor.forClass(Wrapper.class);
        verify(socialTopicMapper).selectPage(any(), captor.capture());
        String sql = captor.getValue().getSqlSegment();
        assertTrue(sql.contains("status"), "热门话题 SQL 应含 status 过滤: " + sql);
        assertTrue(sql.contains("post_count"), "热门话题 SQL 应按 post_count 排序: " + sql);
    }

    @Test
    void searchTopicsFiltersStatusEqOne() {
        Page<SocialTopic> page = new Page<>(1, 20);
        page.setRecords(List.of());
        when(socialTopicMapper.selectPage(any(), any())).thenReturn(page);

        topicService.searchTopics("健身", 1, 20);

        ArgumentCaptor<Wrapper<SocialTopic>> captor = ArgumentCaptor.forClass(Wrapper.class);
        verify(socialTopicMapper).selectPage(any(), captor.capture());
        String sql = captor.getValue().getSqlSegment();
        assertTrue(sql.contains("status"), "搜索话题 SQL 应含 status 过滤: " + sql);
        assertTrue(sql.contains("title"), "搜索话题 SQL 应含 title 模糊条件: " + sql);
    }
}
