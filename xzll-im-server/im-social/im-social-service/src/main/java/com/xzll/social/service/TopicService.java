package com.xzll.social.service;

import com.baomidou.mybatisplus.extension.service.IService;
import com.xzll.social.entity.mysql.SocialTopic;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026/3/28
 * @Description: 话题服务接口
 */
public interface TopicService extends IService<SocialTopic> {

    /**
     * 创建话题
     *
     * @param topic 话题信息
     * @return 是否成功
     */
    boolean createTopic(SocialTopic topic);

    /**
     * 根据ID查询话题详情
     *
     * @param topicId 话题ID
     * @return 话题信息
     */
    SocialTopic getTopicById(String topicId);

    /**
     * 查询热门话题列表
     *
     * @param currentPage 当前页码
     * @param pageSize    每页大小
     * @return 话题列表
     */
    List<SocialTopic> getHotTopics(int currentPage, int pageSize);

    /**
     * 搜索话题
     *
     * @param keyword     搜索关键字
     * @param currentPage 当前页码
     * @param pageSize    每页大小
     * @return 话题列表
     */
    List<SocialTopic> searchTopics(String keyword, int currentPage, int pageSize);
}
