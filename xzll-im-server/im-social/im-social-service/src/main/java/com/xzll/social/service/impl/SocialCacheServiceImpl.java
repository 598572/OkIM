package com.xzll.social.service.impl;

import com.xzll.common.constant.ImConstant.RedisKeyConstant;
import com.xzll.social.service.SocialCacheService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.redisson.api.GeoUnit;
import org.redisson.api.RBucket;
import org.redisson.api.RGeo;
import org.redisson.api.RScoredSortedSet;
import org.redisson.api.RSet;
import org.redisson.api.RedissonClient;
import org.redisson.client.codec.StringCodec;
import org.springframework.stereotype.Service;

import java.util.ArrayList;
import java.util.Collection;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;

/**
 * @Author: hzz
 * @Date: 2026/4/1
 * @Description: 社交模块Redis缓存服务实现
 */
@Slf4j
@Service
public class SocialCacheServiceImpl implements SocialCacheService {

    @Resource
    private RedissonClient redissonClient;

    // ======================== GEO 操作 ========================

    @Override
    public void addUserGeo(String userId, double longitude, double latitude) {
        try {
            RGeo<String> geo = redissonClient.getGeo(RedisKeyConstant.SOCIAL_GEO_USER, StringCodec.INSTANCE);
            geo.add(longitude, latitude, userId);
        } catch (Exception e) {
            log.error("【社交缓存】添加用户GEO失败 - userId:{}", userId, e);
        }
    }

    @Override
    public void removeUserGeo(String userId) {
        try {
            RGeo<String> geo = redissonClient.getGeo(RedisKeyConstant.SOCIAL_GEO_USER, StringCodec.INSTANCE);
            geo.remove(userId);
        } catch (Exception e) {
            log.error("【社交缓存】移除用户GEO失败 - userId:{}", userId, e);
        }
    }

    @Override
    public Map<String, Double> getNearbyUserIds(double longitude, double latitude, double distanceKm, int limit) {
        Map<String, Double> result = new HashMap<>();
        try {
            RGeo<String> geo = redissonClient.getGeo(RedisKeyConstant.SOCIAL_GEO_USER, StringCodec.INSTANCE);
            Map<String, Double> distances = geo.radiusWithDistance(longitude, latitude, distanceKm, GeoUnit.KILOMETERS, limit);
            if (distances != null) {
                for (Map.Entry<String, Double> entry : distances.entrySet()) {
                    result.put(entry.getKey(), Math.round(entry.getValue() * 10.0) / 10.0);
                }
            }
        } catch (Exception e) {
            log.error("【社交缓存】查询附近用户GEO失败", e);
        }
        return result;
    }

    @Override
    public void addActivityGeo(String activityId, double longitude, double latitude) {
        try {
            RGeo<String> geo = redissonClient.getGeo(RedisKeyConstant.SOCIAL_GEO_ACTIVITY, StringCodec.INSTANCE);
            geo.add(longitude, latitude, activityId);
        } catch (Exception e) {
            log.error("【社交缓存】添加活动GEO失败 - activityId:{}", activityId, e);
        }
    }

    @Override
    public void removeActivityGeo(String activityId) {
        try {
            RGeo<String> geo = redissonClient.getGeo(RedisKeyConstant.SOCIAL_GEO_ACTIVITY, StringCodec.INSTANCE);
            geo.remove(activityId);
        } catch (Exception e) {
            log.error("【社交缓存】移除活动GEO失败 - activityId:{}", activityId, e);
        }
    }

    @Override
    public Map<String, Double> getNearbyActivityIds(double longitude, double latitude, double distanceKm, int limit) {
        Map<String, Double> result = new HashMap<>();
        try {
            RGeo<String> geo = redissonClient.getGeo(RedisKeyConstant.SOCIAL_GEO_ACTIVITY, StringCodec.INSTANCE);
            Map<String, Double> distances = geo.radiusWithDistance(longitude, latitude, distanceKm, GeoUnit.KILOMETERS, limit);
            if (distances != null) {
                for (Map.Entry<String, Double> entry : distances.entrySet()) {
                    result.put(entry.getKey(), Math.round(entry.getValue() * 10.0) / 10.0);
                }
            }
        } catch (Exception e) {
            log.error("【社交缓存】查询附近活动GEO失败", e);
        }
        return result;
    }

    // ======================== 点赞缓存 ========================

    @Override
    public boolean isLiked(String postId, String userId) {
        try {
            RSet<String> set = redissonClient.getSet(
                    RedisKeyConstant.SOCIAL_LIKE_POST_PREFIX + postId, StringCodec.INSTANCE);
            return set.contains(userId);
        } catch (Exception e) {
            log.error("【社交缓存】查询点赞状态失败 - postId:{}, userId:{}", postId, userId, e);
            return false;
        }
    }

    @Override
    public boolean like(String postId, String userId) {
        try {
            RSet<String> set = redissonClient.getSet(
                    RedisKeyConstant.SOCIAL_LIKE_POST_PREFIX + postId, StringCodec.INSTANCE);
            set.add(userId);
            set.expire(24, TimeUnit.HOURS);
            markDirty(postId);
            return true;
        } catch (Exception e) {
            log.error("【社交缓存】点赞失败 - postId:{}, userId:{}", postId, userId, e);
            return false;
        }
    }

    @Override
    public boolean unlike(String postId, String userId) {
        try {
            RSet<String> set = redissonClient.getSet(
                    RedisKeyConstant.SOCIAL_LIKE_POST_PREFIX + postId, StringCodec.INSTANCE);
            set.remove(userId);
            markDirty(postId);
            return true;
        } catch (Exception e) {
            log.error("【社交缓存】取消点赞失败 - postId:{}, userId:{}", postId, userId, e);
            return false;
        }
    }

    @Override
    public long getLikeCount(String postId) {
        try {
            RSet<String> set = redissonClient.getSet(
                    RedisKeyConstant.SOCIAL_LIKE_POST_PREFIX + postId, StringCodec.INSTANCE);
            return set.size();
        } catch (Exception e) {
            log.error("【社交缓存】获取点赞数失败 - postId:{}", postId, e);
            return -1;
        }
    }

    @Override
    public List<String> getDirtyPostIds(int limit) {
        try {
            RScoredSortedSet<String> dirtySet = redissonClient.getScoredSortedSet(
                    RedisKeyConstant.SOCIAL_LIKE_DIRTY, StringCodec.INSTANCE);
            Collection<String> ids = dirtySet.valueRange(0, limit - 1);
            return new ArrayList<>(ids);
        } catch (Exception e) {
            log.error("【社交缓存】获取脏数据列表失败", e);
            return List.of();
        }
    }

    @Override
    public void removeDirty(String postId) {
        try {
            RScoredSortedSet<String> dirtySet = redissonClient.getScoredSortedSet(
                    RedisKeyConstant.SOCIAL_LIKE_DIRTY, StringCodec.INSTANCE);
            dirtySet.remove(postId);
        } catch (Exception e) {
            log.error("【社交缓存】移除脏数据失败 - postId:{}", postId, e);
        }
    }

    private void markDirty(String postId) {
        try {
            RScoredSortedSet<String> dirtySet = redissonClient.getScoredSortedSet(
                    RedisKeyConstant.SOCIAL_LIKE_DIRTY, StringCodec.INSTANCE);
            dirtySet.add(System.currentTimeMillis(), postId);
        } catch (Exception e) {
            log.error("【社交缓存】标记脏数据失败 - postId:{}", postId, e);
        }
    }

    // ======================== 帖子详情缓存 ========================

    @Override
    public String getCachedPost(String postId) {
        try {
            RBucket<String> bucket = redissonClient.getBucket(
                    RedisKeyConstant.SOCIAL_POST_DETAIL_PREFIX + postId, StringCodec.INSTANCE);
            return bucket.get();
        } catch (Exception e) {
            log.error("【社交缓存】获取帖子详情缓存失败 - postId:{}", postId, e);
            return null;
        }
    }

    @Override
    public void setCachedPost(String postId, String json) {
        try {
            RBucket<String> bucket = redissonClient.getBucket(
                    RedisKeyConstant.SOCIAL_POST_DETAIL_PREFIX + postId, StringCodec.INSTANCE);
            bucket.set(json, 30, TimeUnit.MINUTES);
        } catch (Exception e) {
            log.error("【社交缓存】设置帖子详情缓存失败 - postId:{}", postId, e);
        }
    }

    @Override
    public void removeCachedPost(String postId) {
        try {
            RBucket<String> bucket = redissonClient.getBucket(
                    RedisKeyConstant.SOCIAL_POST_DETAIL_PREFIX + postId, StringCodec.INSTANCE);
            bucket.delete();
        } catch (Exception e) {
            log.error("【社交缓存】删除帖子详情缓存失败 - postId:{}", postId, e);
        }
    }

    // ======================== 热门动态 ========================

    @Override
    public List<String> getHotPostIds(int start, int end) {
        try {
            RScoredSortedSet<String> zset = redissonClient.getScoredSortedSet(
                    RedisKeyConstant.SOCIAL_HOT_POSTS, StringCodec.INSTANCE);
            Collection<String> ids = zset.valueRangeReversed(start, end);
            return new ArrayList<>(ids);
        } catch (Exception e) {
            log.error("【社交缓存】获取热门帖子列表失败", e);
            return List.of();
        }
    }

    @Override
    public void addHotPost(String postId, double score) {
        try {
            RScoredSortedSet<String> zset = redissonClient.getScoredSortedSet(
                    RedisKeyConstant.SOCIAL_HOT_POSTS, StringCodec.INSTANCE);
            zset.add(score, postId);
            zset.expire(24, TimeUnit.HOURS);
        } catch (Exception e) {
            log.error("【社交缓存】添加热门帖子失败 - postId:{}", postId, e);
        }
    }

    @Override
    public void removeHotPost(String postId) {
        try {
            RScoredSortedSet<String> zset = redissonClient.getScoredSortedSet(
                    RedisKeyConstant.SOCIAL_HOT_POSTS, StringCodec.INSTANCE);
            zset.remove(postId);
        } catch (Exception e) {
            log.error("【社交缓存】移除热门帖子失败 - postId:{}", postId, e);
        }
    }

    // ======================== 推荐用户 ========================

    @Override
    public List<String> getRecommendedUserIds(int start, int end) {
        try {
            RScoredSortedSet<String> zset = redissonClient.getScoredSortedSet(
                    RedisKeyConstant.SOCIAL_RECOMMEND_USERS, StringCodec.INSTANCE);
            Collection<String> ids = zset.valueRangeReversed(start, end);
            return new ArrayList<>(ids);
        } catch (Exception e) {
            log.error("【社交缓存】获取推荐用户列表失败", e);
            return List.of();
        }
    }

    @Override
    public void addRecommendedUser(String userId, double score) {
        try {
            RScoredSortedSet<String> zset = redissonClient.getScoredSortedSet(
                    RedisKeyConstant.SOCIAL_RECOMMEND_USERS, StringCodec.INSTANCE);
            zset.add(score, userId);
            zset.expire(1, TimeUnit.HOURS);
        } catch (Exception e) {
            log.error("【社交缓存】添加推荐用户失败 - userId:{}", userId, e);
        }
    }
}
