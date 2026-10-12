package com.xzll.social.task;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.xzll.social.entity.mysql.SocialLike;
import com.xzll.social.entity.mysql.SocialPost;
import com.xzll.social.mapper.SocialLikeMapper;
import com.xzll.social.mapper.SocialPostMapper;
import com.xzll.social.service.SocialCacheService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026/4/1
 * @Description: 定时同步Redis点赞数据到MySQL（每5秒执行）
 */
@Slf4j
@Component
public class SocialLikeSyncTask {

    @Resource
    private SocialCacheService socialCacheService;

    @Resource
    private SocialPostMapper socialPostMapper;

    @Resource
    private SocialLikeMapper socialLikeMapper;

    @Scheduled(fixedRate = 5000)
    public void syncLikeData() {
        List<String> dirtyPostIds = socialCacheService.getDirtyPostIds(100);
        if (dirtyPostIds.isEmpty()) {
            return;
        }

        for (String postId : dirtyPostIds) {
            try {
                syncSinglePost(postId);
                socialCacheService.removeDirty(postId);
            } catch (Exception e) {
                log.error("【点赞同步】同步postId:{}失败", postId, e);
            }
        }
    }

    private void syncSinglePost(String postId) {
        long redisCount = socialCacheService.getLikeCount(postId);
        if (redisCount < 0) {
            return;
        }

        // 更新帖子的like_count
        SocialPost post = socialPostMapper.selectById(Long.parseLong(postId));
        if (post != null) {
            post.setLikeCount((int) redisCount);
            socialPostMapper.updateById(post);
        }

        // 同步social_like表的差异：Redis Set中的userId → 不在DB中则insert
        // 这里简化处理：仅同步like_count。实际的insert/delete按需可以扩展
        log.debug("【点赞同步】postId:{} likeCount同步为{}", postId, redisCount);
    }
}
