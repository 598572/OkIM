package com.xzll.social.service.impl;

import cn.hutool.json.JSONUtil;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.baomidou.mybatisplus.extension.service.impl.ServiceImpl;
import com.xzll.social.entity.mysql.SocialTopic;
import com.xzll.social.mapper.SocialTopicMapper;
import com.xzll.social.service.TopicService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026/3/28
 * @Description: 话题服务实现
 */
@Service
@Slf4j
public class TopicServiceImpl extends ServiceImpl<SocialTopicMapper, SocialTopic> implements TopicService {

    @Resource
    private SocialTopicMapper socialTopicMapper;

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean createTopic(SocialTopic topic) {
        log.info("创建话题_入参: {}", JSONUtil.toJsonStr(topic));
        try {
            topic.setId(null);
            int result = socialTopicMapper.insert(topic);
            log.info("创建话题_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("创建话题失败", e);
            return false;
        }
    }

    @Override
    public SocialTopic getTopicById(String topicId) {
        log.info("查询话题详情_topicId: {}", topicId);
        try {
            return socialTopicMapper.selectOne(
                    Wrappers.lambdaQuery(SocialTopic.class)
                            .eq(SocialTopic::getId, Long.parseLong(topicId))
                            .eq(SocialTopic::getStatus, 1)
            );
        } catch (Exception e) {
            log.error("查询话题详情失败", e);
            return null;
        }
    }

    @Override
    public List<SocialTopic> getHotTopics(int currentPage, int pageSize) {
        log.info("查询热门话题_currentPage: {}, pageSize: {}", currentPage, pageSize);
        try {
            LambdaQueryWrapper<SocialTopic> wrapper = Wrappers.lambdaQuery(SocialTopic.class)
                    .eq(SocialTopic::getStatus, 1) // 只显示上架话题，下架真实生效
                    .orderByDesc(SocialTopic::getPostCount);
            Page<SocialTopic> page = new Page<>(currentPage, pageSize);
            return socialTopicMapper.selectPage(page, wrapper).getRecords();
        } catch (Exception e) {
            log.error("查询热门话题失败", e);
            return List.of();
        }
    }

    @Override
    public List<SocialTopic> searchTopics(String keyword, int currentPage, int pageSize) {
        log.info("搜索话题_keyword: {}, currentPage: {}, pageSize: {}", keyword, currentPage, pageSize);
        try {
            LambdaQueryWrapper<SocialTopic> wrapper = Wrappers.lambdaQuery(SocialTopic.class)
                    .like(SocialTopic::getTitle, keyword)
                    .eq(SocialTopic::getStatus, 1) // 只显示上架话题，下架真实生效
                    .orderByDesc(SocialTopic::getPostCount);
            Page<SocialTopic> page = new Page<>(currentPage, pageSize);
            return socialTopicMapper.selectPage(page, wrapper).getRecords();
        } catch (Exception e) {
            log.error("搜索话题失败", e);
            return List.of();
        }
    }
}
