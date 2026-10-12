package com.xzll.console.service;

import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.xzll.console.vo.SocialTopicVO;

/**
 * 话题管理服务
 *
 * @author xzll
 */
public interface TopicManageService {

    /**
     * 分页查询话题
     *
     * @param current 页码
     * @param size    每页大小
     * @param keyword 标题模糊关键词（可为空）
     * @param status  状态过滤（空=全部）
     * @return 话题分页
     */
    Page<SocialTopicVO> pageTopics(long current, long size, String keyword, Integer status);

    /**
     * 话题详情
     *
     * @param id 话题ID
     * @return 话题信息，不存在抛 RuntimeException("话题不存在")
     */
    SocialTopicVO getTopicDetail(Long id);

    /**
     * 上架/下架话题
     *
     * @param id      话题ID
     * @param status  状态：0-下架，1-上架
     * @param adminId 操作管理员ID
     */
    void updateTopicStatus(Long id, Integer status, String adminId);
}
