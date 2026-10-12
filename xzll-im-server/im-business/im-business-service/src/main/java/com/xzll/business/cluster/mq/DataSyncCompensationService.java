package com.xzll.business.cluster.mq;

import com.xzll.business.entity.mongo.DataSyncDeadLetter;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.stereotype.Service;

import jakarta.annotation.PostConstruct;
import jakarta.annotation.Resource;
import java.util.Collections;
import java.util.Date;
import java.util.List;

/**
 * ch08批B（R13 data-sync 持久补偿）：补偿记录的落表与状态机（PENDING/SENT/DEAD）。
 *
 * ch08批B：本类为新增 seam，方法体由主会话接线实现；方法契约以
 * DataSyncCompensationServiceTest / RocketMqProducerWrapDataSyncCallbackTest 三个测试文件为准。
 *
 * 状态机契约（务必按测试钉死的语义实现）：
 *  - recordFailure：幂等 upsert（_id=eventId）。首次失败 retryCount=1、status=PENDING；
 *    之后每失败一次 retryCount+1；retryCount+1 > maxRetries 时 status=DEAD；
 *    nextRetryAt = now + min(baseBackoffMs * 2^(retryCount-1), maxBackoffMs)（指数退避，DEAD 可不设）；
 *    落表自身必须 try-catch（Mongo 不可用时不得向调用方/MQ 回调线程抛异常，即“防连坐”）。
 *  - markSent：按 eventId 置 status=SENT + updateTime，retryCount 不动。
 *  - findDuePending：查询 status=PENDING 且 nextRetryAt<=now，按 nextRetryAt 升序，limit=batchSize。
 *
 * 注意：本类只依赖 MongoTemplate，不依赖 RocketMqProducerWrap（避免循环依赖，
 * Spring Boot 3 默认禁止循环引用）；重发动作由 DataSyncCompensationTask 完成对两者的编排。
 */
@Slf4j
@Service
public class DataSyncCompensationService {

    public static final String COLLECTION_NAME = "data_sync_dead_letter";
    public static final String STATUS_PENDING = "PENDING";
    public static final String STATUS_SENT = "SENT";
    public static final String STATUS_DEAD = "DEAD";

    /**
     * 最大重试次数：retryCount 超过该值置 DEAD（默认 5 次）。
     */
    @Value("${im.datasync.compensation.max-retries:5}")
    private int maxRetries;

    /**
     * 首次退避基线（毫秒），默认 10s。
     */
    @Value("${im.datasync.compensation.base-backoff-ms:10000}")
    private long baseBackoffMs;

    /**
     * 退避上限（毫秒），默认 10min。
     */
    @Value("${im.datasync.compensation.max-backoff-ms:600000}")
    private long maxBackoffMs;

    @Resource
    private MongoTemplate mongoTemplate;

    /**
     * 创建 {'status': 1, 'nextRetryAt': 1} 复合索引（若实体注解未被 auto-index-creation 处理）。
     */
    @PostConstruct
    public void ensureIndexes() {
        try {
            mongoTemplate.indexOps(DataSyncDeadLetter.class).ensureIndex(
                new org.springframework.data.mongodb.core.index.Index()
                    .on("status", org.springframework.data.domain.Sort.Direction.ASC)
                    .on("nextRetryAt", org.springframework.data.domain.Sort.Direction.ASC)
                    .named("idx_status_nextRetryAt"));
        } catch (Exception e) {
            log.warn("补偿表索引创建失败（不影响主流程）", e);
        }
    }

    /**
     * data-sync 事件发送失败落补偿表（RocketMqProducerWrap 的 onException / 同步提交失败均调此方法）。
     *
     * @param eventId     提交时生成的 UUID（同一次提交 onSuccess/onException 共用）
     * @param eventType   ClusterEvent.clusterEventType
     * @param topic       原始 topic
     * @param balanceId   顺序负载 id（chatId）
     * @param payloadJson ClusterEvent.data 原文，重发时原样回放
     * @param failReason  失败原因（异常 message 摘要）
     */
    public void recordFailure(String eventId, Integer eventType, String topic,
                              String balanceId, String payloadJson, String failReason) {
        // 防连坐：落表自身任何异常只记日志，不得向 MQ 回调线程/调用方抛出
        try {
            Date now = new Date();
            org.springframework.data.mongodb.core.query.Query query = org.springframework.data.mongodb.core.query.Query.query(
                org.springframework.data.mongodb.core.query.Criteria.where("_id").is(eventId));
            DataSyncDeadLetter existing = mongoTemplate.findOne(query, DataSyncDeadLetter.class);
            if (existing == null) {
                DataSyncDeadLetter dl = new DataSyncDeadLetter();
                dl.setEventId(eventId);
                dl.setEventType(eventType);
                dl.setTopic(topic);
                dl.setBalanceId(balanceId);
                dl.setPayloadJson(payloadJson);
                dl.setFailReason(failReason);
                int count = 1;
                dl.setRetryCount(count);
                dl.setStatus(count > maxRetries ? STATUS_DEAD : STATUS_PENDING);
                dl.setNextRetryAt(nextBackoffAt(now, count));
                dl.setCreateTime(now);
                dl.setUpdateTime(now);
                try {
                    mongoTemplate.insert(dl);
                } catch (org.springframework.dao.DuplicateKeyException e) {
                    // 并发回调下首落冲突：按幂等语义忽略（下一次失败会走递增分支）
                }
            } else {
                int newCount = (existing.getRetryCount() == null ? 1 : existing.getRetryCount()) + 1;
                org.springframework.data.mongodb.core.query.Update update =
                    new org.springframework.data.mongodb.core.query.Update()
                        .set("retryCount", newCount)
                        .set("failReason", failReason)
                        .set("updateTime", now);
                if (newCount > maxRetries) {
                    update.set("status", STATUS_DEAD);
                } else {
                    update.set("status", STATUS_PENDING);
                    update.set("nextRetryAt", nextBackoffAt(now, newCount));
                }
                mongoTemplate.updateFirst(query, update, DataSyncDeadLetter.class);
            }
        } catch (Exception e) {
            log.error("补偿记录落表失败（防连坐）- eventId: {}, topic: {}", eventId, topic, e);
        }
    }

    /** 指数退避：baseBackoffMs * 2^(retryCount-1)，封顶 maxBackoffMs */
    private Date nextBackoffAt(Date now, int retryCount) {
        long backoff = Math.min(baseBackoffMs * (1L << Math.min(retryCount - 1, 20)), maxBackoffMs);
        return new Date(now.getTime() + backoff);
    }

    /**
     * 发送成功（SendCallback.onSuccess）后按 eventId 关闭补偿记录。
     */
    public void markSent(String eventId) {
        try {
            mongoTemplate.updateFirst(
                org.springframework.data.mongodb.core.query.Query.query(
                    org.springframework.data.mongodb.core.query.Criteria.where("_id").is(eventId)),
                new org.springframework.data.mongodb.core.query.Update()
                    .set("status", STATUS_SENT)
                    .set("updateTime", new Date()),
                DataSyncDeadLetter.class);
        } catch (Exception e) {
            log.error("补偿记录关闭失败（防连坐）- eventId: {}", eventId, e);
        }
    }

    /**
     * 查询到期待重发记录（重发定时任务入口数据源）。
     *
     * @param now       当前时间
     * @param batchSize 单次扫描上限
     */
    public List<DataSyncDeadLetter> findDuePending(Date now, int batchSize) {
        try {
            return mongoTemplate.find(
                org.springframework.data.mongodb.core.query.Query.query(
                    org.springframework.data.mongodb.core.query.Criteria
                        .where("status").is(STATUS_PENDING)
                        .and("nextRetryAt").lte(now))
                    .with(org.springframework.data.domain.Sort.by(
                        org.springframework.data.domain.Sort.Direction.ASC, "nextRetryAt"))
                    .limit(batchSize),
                DataSyncDeadLetter.class);
        } catch (Exception e) {
            log.error("查询到期待重发记录失败", e);
            return Collections.emptyList();
        }
    }
}
