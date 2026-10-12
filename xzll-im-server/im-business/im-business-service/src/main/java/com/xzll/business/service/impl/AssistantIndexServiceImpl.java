package com.xzll.business.service.impl;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ObjectNode;
import com.xzll.business.config.nacos.AssistantAiConfig;
import com.xzll.business.entity.mysql.AssistantIndexGrant;
import com.xzll.business.entity.mysql.AssistantIndexJob;
import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.mapper.AssistantIndexGrantMapper;
import com.xzll.business.mapper.AssistantIndexJobMapper;
import com.xzll.business.service.AiServiceClient;
import com.xzll.business.service.AssistantIndexService;
import com.xzll.business.service.ConversationSettingsService;
import com.xzll.common.util.msgId.SnowflakeIdService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.data.domain.Sort;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Criteria;
import org.springframework.data.mongodb.core.query.Query;
import org.springframework.data.mongodb.core.query.Update;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * 消息助手索引服务实现（CH12-B）。
 *
 * 设计（开发方案 §7.1）：
 * - 落库后通知只登记「待索引标记」（Mongo im_assistant_index_pending，不带原文）；
 * - 调度器把有标记的授权打包成 REALTIME 作业投给 Python；回填用 BACKFILL 作业按水位扫历史；
 * - Python 取数时 Java 现场复核撤回/授权（乱序旧事件不能复活撤回内容）；
 * - 失效标记经同一取数通道返回墓碑，Python 据此删除已建向量。
 */
@Slf4j
@Service
public class AssistantIndexServiceImpl implements AssistantIndexService {

    private static final ObjectMapper MAPPER = new ObjectMapper();
    /** Mongo 待索引标记集合（AI 主链路之外的业务侧状态） */
    public static final String PENDING_COLLECTION = "im_assistant_index_pending";

    @Resource
    private AssistantIndexGrantMapper grantMapper;

    @Resource
    private AssistantIndexJobMapper jobMapper;

    @Resource
    private MongoTemplate mongoTemplate;

    @Resource
    private AiServiceClient aiServiceClient;

    @Resource
    private AssistantAiConfig aiConfig;

    @Resource
    private SnowflakeIdService snowflakeIdService;

    @Resource
    private ConversationSettingsService conversationSettingsService;

    // ------------------------------------------------------------ 授权

    @Override
    public AssistantIndexGrant ensurePersonalGrant(String userId, String chatId, String chatType) {
        AssistantIndexGrant existing = grantMapper.selectOne(
                new LambdaQueryWrapper<AssistantIndexGrant>()
                        .eq(AssistantIndexGrant::getGrantType, AssistantIndexGrant.TYPE_PERSONAL)
                        .eq(AssistantIndexGrant::getUserId, userId)
                        .eq(AssistantIndexGrant::getChatId, chatId)
                        .last("LIMIT 1"));
        if (existing != null) {
            if (AssistantIndexGrant.STATUS_ACTIVE.equals(existing.getStatus())) {
                return existing;
            }
            // 曾被撤销：重新激活并回填缺口
            existing.setStatus(AssistantIndexGrant.STATUS_ACTIVE);
            existing.setRevokedAt(null);
            grantMapper.updateById(existing);
            createJob(existing.getId(), AssistantIndexJob.TYPE_BACKFILL);
            return existing;
        }
        AssistantIndexGrant grant = new AssistantIndexGrant();
        grant.setId(Long.parseLong(snowflakeIdService.generateSimpleMessageId()));
        grant.setGrantType(AssistantIndexGrant.TYPE_PERSONAL);
        grant.setUserId(userId);
        grant.setChatId(chatId);
        grant.setChatType(chatType);
        grant.setStatus(AssistantIndexGrant.STATUS_ACTIVE);
        // 可见时间下界：个人清空水位（仅清自己视角），未清空为 0
        Long clearTime = conversationSettingsService.getClearTime(userId, chatId);
        grant.setVisibleFromMs(clearTime == null ? 0L : clearTime + 1);
        grant.setWatermarkTimeMs(0L);
        grantMapper.insert(grant);
        createJob(grant.getId(), AssistantIndexJob.TYPE_BACKFILL);
        log.info("创建个人索引授权 grantId={} user={} chat={}", grant.getId(), userId, chatId);
        return grant;
    }

    @Override
    public void revokeGrant(Long grantId, String reason) {
        grantMapper.update(null, new LambdaUpdateWrapper<AssistantIndexGrant>()
                .eq(AssistantIndexGrant::getId, grantId)
                .eq(AssistantIndexGrant::getStatus, AssistantIndexGrant.STATUS_ACTIVE)
                .set(AssistantIndexGrant::getStatus, AssistantIndexGrant.STATUS_REVOKED)
                .set(AssistantIndexGrant::getRevokedAt, LocalDateTime.now()));
        // 安排删除该授权下的索引：撤销作业由 Python 删除对应向量
        createJob(grantId, AssistantIndexJob.TYPE_INVALIDATE);
        log.info("撤销索引授权 grantId={} reason={}", grantId, reason);
    }

    @Override
    public boolean isGrantActive(Long grantId) {
        if (grantId == null) {
            return false;
        }
        AssistantIndexGrant grant = grantMapper.selectById(grantId);
        return grant != null && AssistantIndexGrant.STATUS_ACTIVE.equals(grant.getStatus());
    }

    @Override
    public String getActiveGroupGrantId(String chatId) {
        AssistantIndexGrant grant = grantMapper.selectOne(
                new LambdaQueryWrapper<AssistantIndexGrant>()
                        .eq(AssistantIndexGrant::getGrantType, AssistantIndexGrant.TYPE_GROUP_PUBLIC)
                        .eq(AssistantIndexGrant::getChatId, chatId)
                        .eq(AssistantIndexGrant::getStatus, AssistantIndexGrant.STATUS_ACTIVE)
                        .last("LIMIT 1"));
        return grant == null ? null : grant.getId().toString();
    }

    // ------------------------------------------------------------ 通知/失效

    @Override
    public void handleNotify(String chatId, String chatType, String msgId, Long msgCreateTime, long version) {
        markPending(chatId, chatType, msgId, msgCreateTime, version, false);
    }

    @Override
    public void handleInvalidate(String chatId, String chatType, String msgId, Long msgCreateTime, long version) {
        markPending(chatId, chatType, msgId, msgCreateTime, version, true);
    }

    private void markPending(String chatId, String chatType, String msgId, Long msgCreateTime,
                             long version, boolean tombstone) {
        try {
            List<AssistantIndexGrant> grants = grantMapper.selectList(
                    new LambdaQueryWrapper<AssistantIndexGrant>()
                            .eq(AssistantIndexGrant::getChatId, chatId)
                            .eq(AssistantIndexGrant::getStatus, AssistantIndexGrant.STATUS_ACTIVE));
            if (grants.isEmpty()) {
                return; // 无助手的会话零开销
            }
            for (AssistantIndexGrant grant : grants) {
                String id = grant.getId() + "_" + msgId;
                // 版本单调：只允许更高版本覆盖（墓碑版本 > 正文版本），乱序旧事件被拒绝
                var update = new Update()
                        .set("grantId", grant.getId())
                        .set("chatId", chatId)
                        .set("msgId", msgId)
                        .set("msgCreateTime", msgCreateTime == null ? 0L : msgCreateTime)
                        .set("version", version)
                        .set("tombstone", tombstone)
                        .set("status", "PENDING")
                        .set("updatedAt", new java.util.Date());
                var result = mongoTemplate.updateFirst(
                        Query.query(Criteria.where("_id").is(id)
                                .and("version").lt(version)),
                        update, PENDING_COLLECTION);
                if (result.getMatchedCount() == 0) {
                    try {
                        update.setOnInsert("createdAt", new java.util.Date());
                        mongoTemplate.insert(Map.of(
                                        "_id", id,
                                        "grantId", grant.getId(),
                                        "chatId", chatId,
                                        "msgId", msgId,
                                        "msgCreateTime", msgCreateTime == null ? 0L : msgCreateTime,
                                        "version", version,
                                        "tombstone", tombstone,
                                        "status", "PENDING",
                                        "createdAt", new java.util.Date(),
                                        "updatedAt", new java.util.Date()),
                                PENDING_COLLECTION);
                    } catch (org.springframework.dao.DuplicateKeyException ignored) {
                        // 已存在同 ID 标记且版本不低于本次：保持现状态（乱序旧事件不复活）
                    }
                }
            }
        } catch (Exception e) {
            log.warn("登记待索引标记失败 msgId={}（补偿回填兜底）", msgId, e);
        }
    }

    // ------------------------------------------------------------ 调度

    @Override
    @Scheduled(fixedDelayString = "${assistant.ai.indexDispatchMs:3000}")
    public void dispatchPendingIndexWork() {
        try {
            // 1) 有待索引标记的授权 → 保证存在一个未完成的 REALTIME 作业
            List<Map<String, Object>> pendingMarkers = mongoTemplate.find(
                    Query.query(Criteria.where("status").is("PENDING")),
                    (Class<Map<String, Object>>) (Class<?>) Map.class, PENDING_COLLECTION);
            List<String> grantIds = pendingMarkers.stream()
                    .map(d -> String.valueOf(d.get("grantId"))).distinct().toList();
            for (String gid : grantIds) {
                long grantId = Long.parseLong(gid);
                Long running = jobMapper.selectCount(new LambdaQueryWrapper<AssistantIndexJob>()
                        .eq(AssistantIndexJob::getGrantId, grantId)
                        .eq(AssistantIndexJob::getJobType, AssistantIndexJob.TYPE_REALTIME)
                        .in(AssistantIndexJob::getStatus, AssistantIndexJob.STATUS_PENDING,
                                AssistantIndexJob.STATUS_RUNNING));
                if (running == 0) {
                    createJob(grantId, AssistantIndexJob.TYPE_REALTIME);
                }
            }
            // 2) 待派发作业 → Python（幂等：同 indexJobId 重复提交复用）
            List<AssistantIndexJob> pending = jobMapper.selectList(
                    new LambdaQueryWrapper<AssistantIndexJob>()
                            .eq(AssistantIndexJob::getStatus, AssistantIndexJob.STATUS_PENDING)
                            .and(w -> w.isNull(AssistantIndexJob::getNextDispatchTime)
                                    .or().le(AssistantIndexJob::getNextDispatchTime, LocalDateTime.now()))
                            .orderByAsc(AssistantIndexJob::getId)
                            .last("LIMIT 10"));
            for (AssistantIndexJob job : pending) {
                dispatchJob(job);
            }
        } catch (Exception e) {
            log.warn("索引作业调度异常", e);
        }
    }

    private void createJob(Long grantId, String jobType) {
        AssistantIndexJob job = new AssistantIndexJob();
        job.setId(Long.parseLong(snowflakeIdService.generateSimpleMessageId()));
        job.setGrantId(grantId);
        job.setJobType(jobType);
        job.setStatus(AssistantIndexJob.STATUS_PENDING);
        job.setDispatchAttempts(0);
        job.setIndexedCount(0);
        jobMapper.insert(job);
    }

    private synchronized void dispatchJob(AssistantIndexJob job) {
        AssistantIndexGrant grant = grantMapper.selectById(job.getGrantId());
        if (grant == null) {
            jobMapper.update(null, new LambdaUpdateWrapper<AssistantIndexJob>()
                    .eq(AssistantIndexJob::getId, job.getId())
                    .set(AssistantIndexJob::getStatus, AssistantIndexJob.STATUS_FAILED)
                    .set(AssistantIndexJob::getErrorMsg, "授权不存在"));
            return;
        }
        ObjectNode payload = MAPPER.createObjectNode();
        payload.put("indexJobId", job.getId().toString());
        payload.put("indexGrantId", grant.getId().toString());
        payload.put("jobType", job.getJobType());
        payload.put("chatId", grant.getChatId());
        payload.put("chatType", grant.getChatType());
        payload.put("visibleFromMs", grant.getVisibleFromMs() == null ? 0 : grant.getVisibleFromMs());
        payload.put("watermarkTimeMs", grant.getWatermarkTimeMs() == null ? 0 : grant.getWatermarkTimeMs());
        if (grant.getWatermarkMsgId() != null) {
            payload.put("watermarkMsgId", grant.getWatermarkMsgId());
        }
        try {
            AiServiceClient.AiResponse resp = aiServiceClient.submitIndexJob(
                    MAPPER.writeValueAsString(payload));
            if (resp.accepted()) {
                jobMapper.update(null, new LambdaUpdateWrapper<AssistantIndexJob>()
                        .eq(AssistantIndexJob::getId, job.getId())
                        .eq(AssistantIndexJob::getStatus, AssistantIndexJob.STATUS_PENDING)
                        .set(AssistantIndexJob::getStatus, AssistantIndexJob.STATUS_RUNNING));
                return;
            }
            markIndexJobRetry(job, "AI服务返回 HTTP " + resp.httpStatus);
        } catch (Exception e) {
            markIndexJobRetry(job, "AI服务不可达: " + e.getMessage());
        }
    }

    private void markIndexJobRetry(AssistantIndexJob job, String reason) {
        int attempts = (job.getDispatchAttempts() == null ? 0 : job.getDispatchAttempts()) + 1;
        long backoffMs = 15000L * Math.min(attempts, 6);
        jobMapper.update(null, new LambdaUpdateWrapper<AssistantIndexJob>()
                .eq(AssistantIndexJob::getId, job.getId())
                .eq(AssistantIndexJob::getStatus, AssistantIndexJob.STATUS_PENDING)
                .set(AssistantIndexJob::getDispatchAttempts, attempts)
                .set(AssistantIndexJob::getErrorMsg, reason)
                .set(AssistantIndexJob::getNextDispatchTime,
                        LocalDateTime.now().plusNanos(backoffMs * 1_000_000)));
    }

    // ------------------------------------------------------------ 取数与进度（供内部控制器调用）

    /** 取数结果：items（text 项含原文，tombstone 项为失效标记）+ hasMore + cursor */
    public Map<String, Object> fetchIndexPage(Long indexJobId, Long cursorTimeMs, String cursorMsgId, int limit) {
        AssistantIndexJob job = jobMapper.selectById(indexJobId);
        if (job == null || AssistantIndexJob.STATUS_FAILED.equals(job.getStatus())) {
            throw new IllegalStateException("索引作业不存在或已失败: " + indexJobId);
        }
        AssistantIndexGrant grant = grantMapper.selectById(job.getGrantId());
        if (grant == null || !AssistantIndexGrant.STATUS_ACTIVE.equals(grant.getStatus())) {
            throw new IllegalStateException("授权不存在或已撤销: " + job.getGrantId());
        }

        if (AssistantIndexJob.TYPE_REALTIME.equals(job.getJobType())
                || AssistantIndexJob.TYPE_INVALIDATE.equals(job.getJobType())) {
            return fetchFromPendingQueue(grant, Math.min(Math.max(limit, 1), 100));
        }
        return fetchBackfillPage(grant, cursorTimeMs, cursorMsgId, Math.min(Math.max(limit, 1), 100));
    }

    /** 实时/失效作业：从待索引标记队列取，现场复核撤回与可见性（乱序免疫的关键） */
    private Map<String, Object> fetchFromPendingQueue(AssistantIndexGrant grant, int limit) {
        Query query = new Query(Criteria.where("grantId").is(grant.getId())
                .and("status").is("PENDING"))
                .with(Sort.by(Sort.Direction.ASC, "msgCreateTime", "msgId"))
                .limit(limit);
        List<Map<String, Object>> markers = mongoTemplate.find(query,
                (Class<Map<String, Object>>) (Class<?>) Map.class, PENDING_COLLECTION);
        List<Map<String, Object>> items = new java.util.ArrayList<>();
        for (Map<String, Object> marker : markers) {
            String msgId = String.valueOf(marker.get("msgId"));
            long version = marker.get("version") instanceof Number n ? n.longValue() : 1L;
            boolean tombstone = Boolean.TRUE.equals(marker.get("tombstone"));
            if (tombstone) {
                items.add(Map.of("msgId", msgId, "status", "WITHDRAWN", "version", version));
                continue;
            }
            // 现场复核：取当前可见原文；已撤回/不可见的转为墓碑
            Map<String, Object> current = readVisibleMessage(grant.getChatId(), msgId);
            if (current == null) {
                items.add(Map.of("msgId", msgId, "status", "WITHDRAWN", "version", version));
            } else {
                current.put("status", "TEXT");
                current.put("version", version);
                items.add(current);
            }
            // 标记已取
            mongoTemplate.updateFirst(
                    Query.query(Criteria.where("_id").is(grant.getId() + "_" + msgId)),
                    new Update().set("status", "FETCHED")
                            .set("fetchedAt", new java.util.Date()),
                    PENDING_COLLECTION);
        }
        Map<String, Object> result = new HashMap<>();
        result.put("items", items);
        result.put("hasMore", markers.size() >= limit);
        return result;
    }

    /** 回填作业：按水位扫历史原文（只回可见文本），水位推进由进度回报驱动 */
    private Map<String, Object> fetchBackfillPage(AssistantIndexGrant grant,
                                                  Long cursorTimeMs, String cursorMsgId, int limit) {
        boolean groupChat = "GROUP".equals(grant.getChatType());
        long start = backfillStartMs(grant);
        Criteria criteria = Criteria.where("chatId").is(grant.getChatId())
                .and("msgCreateTime").gte(start)
                .and("msgFormat").is(1)
                .andOperator(new Criteria().orOperator(
                        Criteria.where("withdrawFlag").is(0),
                        Criteria.where("withdrawFlag").exists(false)));
        if (cursorTimeMs != null) {
            criteria = new Criteria().andOperator(criteria, new Criteria().orOperator(
                    Criteria.where("msgCreateTime").gt(cursorTimeMs),
                    Criteria.where("msgCreateTime").is(cursorTimeMs).and("msgId").gt(cursorMsgId)));
        }
        Query query = new Query(criteria)
                .with(Sort.by(Sort.Direction.ASC, "msgCreateTime", "msgId"))
                .limit(limit + 1);
        List<?> docs = groupChat
                ? mongoTemplate.find(query, ImGroupMsgRecordMongo.class)
                : mongoTemplate.find(query, ImC2CMsgRecordMongo.class);
        boolean hasMore = docs.size() > limit;
        List<?> page = hasMore ? docs.subList(0, limit) : docs;
        List<Map<String, Object>> items = new java.util.ArrayList<>();
        Long nextTime = cursorTimeMs;
        String nextMsgId = cursorMsgId;
        for (Object doc : page) {
            Map<String, Object> m = toSlim(doc);
            items.add(m);
            nextTime = ((Number) m.get("msgCreateTime")).longValue();
            nextMsgId = String.valueOf(m.get("msgId"));
        }
        Map<String, Object> result = new HashMap<>();
        result.put("items", items);
        result.put("hasMore", hasMore);
        result.put("cursorTimeMs", nextTime);
        result.put("cursorMsgId", nextMsgId);
        return result;
    }

    /**
     * 回填索引起点（E-UX 修复 2026-10-07）：与问答边界同口径。
     * 个人授权必须叠加「个人清空水位」（clearTime+1）——否则用户清空会话前的
     * 消息会被索引进向量，检索命中却在授权复核被全量剔除（top 被不可见旧向量
     * 挤占，问答误答"资料不足"）。
     */
    private long backfillStartMs(AssistantIndexGrant grant) {
        long start = Math.max(grant.getVisibleFromMs(), 0);
        if (AssistantIndexGrant.TYPE_PERSONAL.equals(grant.getGrantType())) {
            Long clearTime = conversationSettingsService.getClearTime(
                    grant.getUserId(), grant.getChatId());
            if (clearTime != null && clearTime + 1 > start) {
                start = clearTime + 1;
            }
        }
        return start;
    }

    /** 进度回报：推进水位/完成作业/清理已取标记 */
    public void reportProgress(Long indexJobId, String status, Long watermarkTimeMs,
                               String watermarkMsgId, Integer indexedCount, String error) {
        AssistantIndexJob job = jobMapper.selectById(indexJobId);
        if (job == null) {
            return;
        }
        LambdaUpdateWrapper<AssistantIndexJob> update = new LambdaUpdateWrapper<AssistantIndexJob>()
                .eq(AssistantIndexJob::getId, job.getId())
                .set(AssistantIndexJob::getStatus, status)
                .set(AssistantIndexJob::getIndexedCount,
                        indexedCount == null ? 0 : indexedCount);
        if (error != null) {
            update.set(AssistantIndexJob::getErrorMsg, error);
        }
        jobMapper.update(null, update);
        if ("SUCCEEDED".equals(status) && watermarkTimeMs != null) {
            grantMapper.update(null, new LambdaUpdateWrapper<AssistantIndexGrant>()
                    .eq(AssistantIndexGrant::getId, job.getGrantId())
                    .set(AssistantIndexGrant::getWatermarkTimeMs, watermarkTimeMs)
                    .set(AssistantIndexGrant::getWatermarkMsgId, watermarkMsgId));
            // 清理该授权已取走的标记
            mongoTemplate.remove(
                    Query.query(Criteria.where("grantId").is(job.getGrantId())
                            .and("status").is("FETCHED")),
                    PENDING_COLLECTION);
        }
    }

    private Map<String, Object> readVisibleMessage(String chatId, String msgId) {
        Query q = new Query(Criteria.where("chatId").is(chatId).and("msgId").is(msgId)
                .andOperator(new Criteria().orOperator(
                        Criteria.where("withdrawFlag").is(0),
                        Criteria.where("withdrawFlag").exists(false))))
                .limit(1);
        ImGroupMsgRecordMongo group = mongoTemplate.findOne(q, ImGroupMsgRecordMongo.class);
        if (group != null) {
            return toSlim(group);
        }
        ImC2CMsgRecordMongo c2c = mongoTemplate.findOne(q, ImC2CMsgRecordMongo.class);
        return c2c == null ? null : toSlim(c2c);
    }

    private Map<String, Object> toSlim(Object doc) {
        Map<String, Object> m = new HashMap<>();
        if (doc instanceof ImC2CMsgRecordMongo c2c) {
            m.put("msgId", c2c.getMsgId());
            m.put("fromUserId", c2c.getFromUserId());
            m.put("msgContent", c2c.getMsgContent());
            m.put("msgFormat", c2c.getMsgFormat());
            m.put("msgCreateTime", c2c.getMsgCreateTime());
        } else if (doc instanceof ImGroupMsgRecordMongo group) {
            m.put("msgId", group.getMsgId());
            m.put("fromUserId", group.getFromUserId());
            m.put("fromNickname", group.getFromNickname());
            m.put("msgContent", group.getMsgContent());
            m.put("msgFormat", group.getMsgFormat());
            m.put("msgCreateTime", group.getMsgCreateTime());
        }
        return m;
    }
}
