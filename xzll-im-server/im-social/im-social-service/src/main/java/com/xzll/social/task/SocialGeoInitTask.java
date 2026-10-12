package com.xzll.social.task;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.xzll.social.entity.mysql.SocialActivity;
import com.xzll.social.entity.mysql.UserProfileExt;
import com.xzll.social.mapper.SocialActivityMapper;
import com.xzll.social.mapper.UserProfileExtMapper;
import com.xzll.social.service.SocialCacheService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.redisson.api.RGeo;
import org.redisson.api.RedissonClient;
import org.redisson.client.codec.StringCodec;
import org.springframework.boot.ApplicationArguments;
import org.springframework.boot.ApplicationRunner;
import org.springframework.stereotype.Component;

import java.util.List;

import static com.xzll.common.constant.ImConstant.RedisKeyConstant.*;

/**
 * @Author: hzz
 * @Date: 2026/4/1
 * @Description: 启动时加载GEO数据到Redis（仅在key为空时执行）
 */
@Slf4j
@Component
public class SocialGeoInitTask implements ApplicationRunner {

    @Resource
    private UserProfileExtMapper userProfileExtMapper;

    @Resource
    private SocialActivityMapper socialActivityMapper;

    @Resource
    private SocialCacheService socialCacheService;

    @Resource
    private RedissonClient redissonClient;

    @Override
    public void run(ApplicationArguments args) {
        initUserGeo();
        initActivityGeo();
    }

    private void initUserGeo() {
        try {
            RGeo<String> geo = redissonClient.getGeo(SOCIAL_GEO_USER, StringCodec.INSTANCE);
            // 仅在key为空时初始化
            if (geo.size() > 0) {
                log.info("【GEO初始化】用户GEO数据已存在(size={})，跳过初始化", geo.size());
                return;
            }

            LambdaQueryWrapper<UserProfileExt> wrapper = Wrappers.lambdaQuery(UserProfileExt.class)
                    .isNotNull(UserProfileExt::getLongitude)
                    .isNotNull(UserProfileExt::getLatitude);
            List<UserProfileExt> users = userProfileExtMapper.selectList(wrapper);

            for (UserProfileExt user : users) {
                socialCacheService.addUserGeo(
                        String.valueOf(user.getUserId()),
                        user.getLongitude().doubleValue(),
                        user.getLatitude().doubleValue()
                );
            }
            log.info("【GEO初始化】用户GEO数据加载完成，共{}条", users.size());
        } catch (Exception e) {
            log.error("【GEO初始化】用户GEO数据加载失败", e);
        }
    }

    private void initActivityGeo() {
        try {
            RGeo<String> geo = redissonClient.getGeo(SOCIAL_GEO_ACTIVITY, StringCodec.INSTANCE);
            if (geo.size() > 0) {
                log.info("【GEO初始化】活动GEO数据已存在(size={})，跳过初始化", geo.size());
                return;
            }

            LambdaQueryWrapper<SocialActivity> wrapper = Wrappers.lambdaQuery(SocialActivity.class)
                    .eq(SocialActivity::getStatus, 1)
                    .isNotNull(SocialActivity::getLongitude)
                    .isNotNull(SocialActivity::getLatitude);
            List<SocialActivity> activities = socialActivityMapper.selectList(wrapper);

            for (SocialActivity activity : activities) {
                socialCacheService.addActivityGeo(
                        String.valueOf(activity.getId()),
                        activity.getLongitude().doubleValue(),
                        activity.getLatitude().doubleValue()
                );
            }
            log.info("【GEO初始化】活动GEO数据加载完成，共{}条", activities.size());
        } catch (Exception e) {
            log.error("【GEO初始化】活动GEO数据加载失败", e);
        }
    }
}
