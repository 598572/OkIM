package com.xzll.business.service.impl;

import com.xzll.business.entity.mongo.ImGroupMemberReadWatermark;
import com.xzll.business.service.ImGroupMsgReadWatermarkService;
import lombok.extern.slf4j.Slf4j;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Criteria;
import org.springframework.data.mongodb.core.query.Query;
import org.springframework.data.mongodb.core.query.Update;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.stereotype.Service;

import jakarta.annotation.Resource;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;
import java.util.stream.Collectors;

/**
 * 群消息已读水位线服务实现（feat-group-read-count）。
 * 以 im_group_member_read_watermark 集合为群已读唯一真相：
 * - upsert 用 $max，水位线只增不减（进页即读到最新位置）
 * - count/find 按 lastReadMsgId>=msgId 算某条消息的已读人数/名单，排除发送者自己
 */
@Service
@Slf4j
public class ImGroupMsgReadWatermarkServiceImpl implements ImGroupMsgReadWatermarkService {

    private static final String WATERMARK_KEY_PREFIX = "group:read:watermark:";
    private static final long CACHE_TTL_SECONDS = 86400L;

    @Resource
    private MongoTemplate mongoTemplate;

    @Resource
    private StringRedisTemplate stringRedisTemplate;

    @Override
    public void upsertWatermark(String groupId, String userId, long lastReadMsgId) {
        Query query = new Query(Criteria.where("groupId").is(groupId).and("userId").is(userId));
        // $max 保证水位线只增不减；setOnInsert 写复合 _id 与业务键
        Update update = new Update()
                .setOnInsert("_id", groupId + "_" + userId)
                .setOnInsert("groupId", groupId)
                .setOnInsert("userId", userId)
                .max("lastReadMsgId", lastReadMsgId)
                .currentDate("updateTime");
        mongoTemplate.upsert(query, update, ImGroupMemberReadWatermark.class);

        // Redis 缓存（Hash）：Java Long 比较保证只增不减（Lua tonumber 是 double，
        // 雪花ID(~2e18) 会丢精度导致水位线缓存不前进）；失败不影响主流程（Mongo 是真相）
        updateCacheMax(groupId, userId, lastReadMsgId);
    }

    @Override
    public long countReadByMsgId(String groupId, long msgId, String excludeUserId) {
        return mongoTemplate.count(new Query(readCriteria(groupId, msgId, excludeUserId)),
                ImGroupMemberReadWatermark.class);
    }

    @Override
    public List<String> findReadUserIds(String groupId, long msgId, String excludeUserId) {
        List<ImGroupMemberReadWatermark> list = mongoTemplate.find(
                new Query(readCriteria(groupId, msgId, excludeUserId)), ImGroupMemberReadWatermark.class);
        return list.stream().map(ImGroupMemberReadWatermark::getUserId).collect(Collectors.toList());
    }

    @Override
    public List<ImGroupMemberReadWatermark> findByGroupId(String groupId) {
        String key = watermarkKey(groupId);
        try {
            Map<Object, Object> entries = stringRedisTemplate.opsForHash().entries(key);
            if (!entries.isEmpty()) {
                List<ImGroupMemberReadWatermark> list = new ArrayList<>(entries.size());
                for (Map.Entry<Object, Object> entry : entries.entrySet()) {
                    ImGroupMemberReadWatermark w = new ImGroupMemberReadWatermark();
                    w.setGroupId(groupId);
                    w.setUserId(String.valueOf(entry.getKey()));
                    w.setLastReadMsgId(Long.parseLong(String.valueOf(entry.getValue())));
                    list.add(w);
                }
                return list;
            }
        } catch (Exception e) {
            log.warn("群已读水位线 Redis 缓存读取失败，回退 Mongo - groupId:{}", groupId, e);
        }

        // 缓存未命中/异常：Mongo 重建并回填缓存
        List<ImGroupMemberReadWatermark> fromMongo = mongoTemplate.find(
                new Query(Criteria.where("groupId").is(groupId)),
                ImGroupMemberReadWatermark.class);
        if (!fromMongo.isEmpty()) {
            rebuildCache(groupId, fromMongo);
        }
        return fromMongo;
    }

    @Override
    public void removeMemberWatermark(String groupId, String userId) {
        try {
            stringRedisTemplate.opsForHash().delete(watermarkKey(groupId), userId);
        } catch (Exception e) {
            log.warn("群已读水位线 Redis 缓存移除成员失败 - groupId:{}, userId:{}", groupId, userId, e);
        }
    }

    @Override
    public void removeGroupWatermarks(String groupId) {
        try {
            stringRedisTemplate.delete(watermarkKey(groupId));
        } catch (Exception e) {
            log.warn("群已读水位线 Redis 缓存删除失败 - groupId:{}", groupId, e);
        }
    }

    private void rebuildCache(String groupId, List<ImGroupMemberReadWatermark> watermarks) {
        for (ImGroupMemberReadWatermark w : watermarks) {
            if (w.getUserId() == null || w.getLastReadMsgId() == null) {
                continue;
            }
            updateCacheMax(groupId, w.getUserId(), w.getLastReadMsgId());
        }
    }

    private void updateCacheMax(String groupId, String userId, long lastReadMsgId) {
        String key = watermarkKey(groupId);
        try {
            Object current = stringRedisTemplate.opsForHash().get(key, userId);
            if (current == null || Long.parseLong(String.valueOf(current)) < lastReadMsgId) {
                stringRedisTemplate.opsForHash().put(key, userId, String.valueOf(lastReadMsgId));
                stringRedisTemplate.expire(key, CACHE_TTL_SECONDS, TimeUnit.SECONDS);
            }
        } catch (Exception e) {
            log.warn("群已读水位线 Redis 缓存写入失败(不影响主流程) - groupId:{}, userId:{}", groupId, userId, e);
        }
    }

    private String watermarkKey(String groupId) {
        return WATERMARK_KEY_PREFIX + groupId;
    }

    @Override
    public long countReadFromWatermarks(List<ImGroupMemberReadWatermark> watermarks, long msgId, String excludeUserId) {
        if (watermarks == null || watermarks.isEmpty()) {
            return 0;
        }
        return watermarks.stream()
                .filter(w -> w.getLastReadMsgId() != null && w.getLastReadMsgId() >= msgId)
                .filter(w -> excludeUserId == null || !excludeUserId.equals(w.getUserId()))
                .count();
    }

    /** 构造「已读到 msgId」的查询条件：groupId + lastReadMsgId>=msgId，可选排除发送者 */
    private Criteria readCriteria(String groupId, long msgId, String excludeUserId) {
        Criteria criteria = Criteria.where("groupId").is(groupId).and("lastReadMsgId").gte(msgId);
        if (excludeUserId != null) {
            criteria.and("userId").ne(excludeUserId);
        }
        return criteria;
    }
}
