package com.xzll.business.service;

import cn.hutool.json.JSONUtil;
import com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.xzll.business.config.nacos.AssistantAiConfig;
import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.entity.mysql.AssistantTask;
import com.xzll.business.mapper.AssistantTaskMapper;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.request.GroupSendMsgAO;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.common.util.ChatIdUtils;
import com.xzll.common.util.msgId.SnowflakeIdService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Criteria;
import org.springframework.data.mongodb.core.query.Query;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;

import java.util.List;
import java.util.Map;

/**
 * 群回答发布器（CH12-D）：独立于群配置服务，任务服务单向依赖，避免循环引用。
 *
 * 发布纪律（开发方案 §7.2）：
 * - 走普通群消息链路（AO→ClusterEvent→MQ→落库+推送），机器人身份，msgFormat=TEXT；
 * - 稳定回复消息ID先持久化（PENDING）再发布，重发沿用同一 ID；
 * - 崩溃窗口由补偿核对「回复是否已落库」决定补发：已落库只补状态（不产生第二次未读），
 *   未落库才重发；"检查一下是否已发送"的口头确认不作数，以 Mongo 落库为准。
 */
@Slf4j
@Service
public class AssistantGroupAnswerPublisher {

    private static final ObjectMapper MAPPER = new ObjectMapper();

    @Resource
    private AssistantTaskMapper taskMapper;

    @Resource
    private AssistantAiConfig aiConfig;

    @Resource
    private SnowflakeIdService snowflakeIdService;

    @Resource
    private com.xzll.business.cluster.mq.RocketMqProducerWrap rocketMqProducerWrap;

    @Resource
    private MongoTemplate mongoTemplate;

    @Resource
    private com.xzll.business.mapper.AssistantGroupConfigMapper groupConfigMapper;

    @Resource
    private com.xzll.business.mapper.AssistantIndexGrantMapper grantMapper;

    @Resource
    private AssistantMessageReader messageReader;

    /**
     * F03（round-3）：发布前复核（资格类）——返回本群公开授权；不允许时返回 null。
     *
     * 在群开关 + ACTIVE 授权之外还核验：
     * 1) scope：必须是本会话的 GROUP_PUBLIC 授权（防串用个人授权）；
     * 2) 发起人当前访问资格：被移出群/退群后不发布。
     * 引用来源核验另见 {@link #citationsStillVisible}（生成后、发布前都要过）。
     * 首次发布与两种补偿窗口（NULL/PENDING）一律经过此检查；失败置 SKIPPED（fail-closed）。
     */
    private com.xzll.business.entity.mysql.AssistantIndexGrant groupPublishAllowed(AssistantTask task) {
        try {
            String groupId = ChatIdUtils.extractGroupIdFromChatId(task.getChatId());
            var config = groupConfigMapper.selectOne(
                    new com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper<com.xzll.business.entity.mysql.AssistantGroupConfig>()
                            .eq(com.xzll.business.entity.mysql.AssistantGroupConfig::getGroupId, groupId)
                            .last("LIMIT 1"));
            if (config == null || config.getEnabled() == null || config.getEnabled() != 1) {
                log.info("群回答复核：群助手已停用，不发布 taskId={} group={}", task.getId(), groupId);
                return null;
            }
            // GROUP_PUBLIC 授权按 chatId（=群会话）登记，status=ACTIVE 有效；
            // round-4：GROUP_PUBLIC 约束放进查询条件——同群 PERSONAL 与 GROUP_PUBLIC
            // 并存时（AssistantIndexService 会为同群创建个人授权），LIMIT 1 无类型约束
            // 可能选中 PERSONAL 而把任务误记 SKIPPED（权限拒绝≠授权误选）
            var grant = grantMapper.selectOne(
                    new com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper<com.xzll.business.entity.mysql.AssistantIndexGrant>()
                            .eq(com.xzll.business.entity.mysql.AssistantIndexGrant::getChatId, task.getChatId())
                            .eq(com.xzll.business.entity.mysql.AssistantIndexGrant::getStatus, "ACTIVE")
                            .eq(com.xzll.business.entity.mysql.AssistantIndexGrant::getGrantType,
                                com.xzll.business.entity.mysql.AssistantIndexGrant.TYPE_GROUP_PUBLIC)
                            .last("LIMIT 1"));
            if (grant == null) {
                log.info("群回答复核：授权不存在或已失效，不发布 taskId={} chat={}", task.getId(), task.getChatId());
                return null;
            }
            // scope 核查：本群公开授权（类型与会话都须匹配，不沿用/串用其他授权）
            if (!com.xzll.business.entity.mysql.AssistantIndexGrant.TYPE_GROUP_PUBLIC.equals(grant.getGrantType())
                    || !task.getChatId().equals(grant.getChatId())) {
                log.info("群回答复核：授权类型/会话不匹配（非本群公开授权），不发布 taskId={} grantType={}",
                        task.getId(), grant.getGrantType());
                return null;
            }
            // 发起人当前访问资格：被移出群后不发布（生成时合法 ≠ 发布时合法）
            if (!messageReader.userCanAccessChat(task.getUserId(), task.getChatId())) {
                log.info("群回答复核：发起人已无该会话访问资格，不发布 taskId={} user={}",
                        task.getId(), task.getUserId());
                return null;
            }
            return grant;
        } catch (Exception e) {
            log.warn("群回答复核异常（fail-closed，不发布） taskId={}", task.getId(), e);
            return null;
        }
    }

    /**
     * F03（round-3）：发布前引用来源核验——全部引用在任务边界内仍可见，且不早于
     * 授权当前公开边界（visibleFromMs，重开助手后不沿用旧时间边界）。来源撤回/
     * 清空/越界 → 不发布（不公开过期文本）。无引用回答（如"资料不足"）无来源可
     * 失效，直接放行。
     */
    private boolean citationsStillVisible(AssistantTask task,
                                          com.xzll.business.entity.mysql.AssistantIndexGrant grant) {
        try {
            JsonNode result = readResult(task);
            if (result == null) {
                return false;
            }
            JsonNode citations = result.path("citations");
            List<String> cites = new java.util.ArrayList<>();
            if (citations.isArray()) {
                for (JsonNode c : citations) {
                    String mid = c.path("msgId").asText("");
                    if (!mid.isBlank()) {
                        cites.add(mid);
                    }
                }
            }
            if (cites.isEmpty()) {
                return true;
            }
            AssistantTask bound = shallowCopyWithStart(task,
                    Math.max(nvl(task.getRangeStartMs()), nvl(grant.getVisibleFromMs())));
            var visible = messageReader.readByMsgIds(bound, cites);
            java.util.Set<String> ids = new java.util.HashSet<>();
            for (Map<String, Object> v : visible) {
                ids.add(String.valueOf(v.get("msgId")));
            }
            if (!ids.containsAll(cites)) {
                log.info("群回答复核：引用来源已失效（撤回/清空/越出当前公开边界），不发布 taskId={} cites={} visible={}",
                        task.getId(), cites, ids);
                return false;
            }
            return true;
        } catch (Exception e) {
            log.warn("群回答引用复核异常（fail-closed，不发布） taskId={}", task.getId(), e);
            return false;
        }
    }

    private static long nvl(Long v) {
        return v == null ? 0L : v;
    }

    /** 只读边界副本：引用核验使用收紧后的范围起点（授权当前公开边界）。 */
    private static AssistantTask shallowCopyWithStart(AssistantTask t, long startMs) {
        AssistantTask copy = new AssistantTask();
        copy.setId(t.getId());
        copy.setUserId(t.getUserId());
        copy.setChatId(t.getChatId());
        copy.setRangeStartMs(startMs);
        copy.setRangeEndMs(t.getRangeEndMs());
        copy.setUpperBoundTimeMs(t.getUpperBoundTimeMs());
        copy.setUpperBoundMsgId(t.getUpperBoundMsgId());
        return copy;
    }

    private void markSkipped(AssistantTask task, String expectStatus) {
        taskMapper.update(null, new LambdaUpdateWrapper<AssistantTask>()
                .eq(AssistantTask::getId, task.getId())
                .eq(expectStatus != null, AssistantTask::getPublishStatus, expectStatus)
                .set(AssistantTask::getPublishStatus, "SKIPPED"));
    }

    /** 回调成功后的群公开任务发布入口 */
    public void publishGroupAnswer(AssistantTask task) {
        if (task.getPublishMsgId() != null) {
            return; // 已有发布意图：由补偿核对
        }
        String botUserId = aiConfig.getBotUserId();
        if (botUserId == null || botUserId.isBlank()) {
            log.warn("群回答缺少机器人身份 taskId={}", task.getId());
            return;
        }
        var grant = groupPublishAllowed(task);
        if (grant == null) {
            markSkipped(task, null); // F03：开关停用/授权失效/发起人失格 → 不公开
            return;
        }
        if (!citationsStillVisible(task, grant)) {
            markSkipped(task, null); // F03：来源已撤回/越出当前公开边界 → 不公开过期文本
            return;
        }
        JsonNode result = readResult(task);
        String answer = buildAnswerText(result);
        if (answer.isBlank()) {
            // R3：无可发布内容置终态 SKIPPED，避免补偿每轮重复扫到；保留原因日志
            log.warn("群回答内容为空，标记 SKIPPED taskId={}", task.getId());
            markSkipped(task, null);
            return;
        }
        String replyMsgId = snowflakeIdService.generateSimpleMessageId();
        int updated = taskMapper.update(null, new LambdaUpdateWrapper<AssistantTask>()
                .eq(AssistantTask::getId, task.getId())
                .isNull(AssistantTask::getPublishMsgId)
                .set(AssistantTask::getPublishMsgId, replyMsgId)
                .set(AssistantTask::getPublishStatus, "PENDING"));
        if (updated == 0) {
            return; // 并发下已有发布意图
        }
        doPublish(task, botUserId, replyMsgId, answer);
    }

    private void doPublish(AssistantTask task, String botUserId, String replyMsgId, String answer) {
        try {
            GroupSendMsgAO ao = new GroupSendMsgAO();
            ao.setMsgId(replyMsgId);
            ao.setFromUserId(botUserId);
            ao.setChatId(task.getChatId());
            ao.setGroupId(ChatIdUtils.extractGroupIdFromChatId(task.getChatId()));
            // M2（作者拍板"每条依据都可点"）：msgFormat=21 AI 回答卡，content=自描述 JSON
            // （text 正文 + citations 逐条人话依据 + fallback 现状全文）。传输/存储/推送链路
            // 对 msgFormat 与 content 原样透传，协议与存储零改动；老版本端识别不了 21 按
            // 纯文本展示（JSON 自描述可读）。reply_info 主依据保留（老端点击仍可跳）。
            ao.setMsgContent(buildAiAnswerCardContent(readResult(task), answer));
            ao.setMsgFormat(com.xzll.common.constant.MsgFormatEnum.AI_ANSWER_CARD.getCode());
            ao.setMsgCreateTime(System.currentTimeMillis());
            ao.setClientMsgId(replyMsgId);
            // E-UX（2026-10-07）：主依据（第一条引用）填回复引用四字段——群内回答的
            // 依据条可点击跳原消息（客户端引用条点击=jumpToMessage）。文字版依据保留。
            JsonNode primary = readResult(task).path("citations").path(0);
            if (primary.has("msgId") && !primary.path("msgId").asText("").isBlank()) {
                ao.setReplyToMsgId(primary.path("msgId").asText());
                String summary = primary.path("summary").asText("");
                ao.setReplyToContent(summary.isBlank() ? "(原文摘要)" : summary);
                ao.setReplyToUserId(primary.path("fromUserId").asText(primary.path("msgId").asText()));
                ao.setReplyToNickname(primary.path("fromNickname").asText(""));
            }
            ClusterEvent event = new ClusterEvent();
            event.setClusterEventType(ImConstant.ClusterEventTypeConstant.GROUP_SEND_MSG);
            event.setData(JSONUtil.toJsonStr(ao));
            boolean ok = rocketMqProducerWrap.sendClusterEvent(
                    ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC, event, task.getChatId());
            if (ok) {
                taskMapper.update(null, new LambdaUpdateWrapper<AssistantTask>()
                        .eq(AssistantTask::getId, task.getId())
                        .set(AssistantTask::getPublishStatus, "PUBLISHED"));
                log.info("群回答已发布 taskId={} replyMsgId={}", task.getId(), replyMsgId);
            } else {
                log.warn("群回答发布 MQ 失败（补偿核对后重发） taskId={}", task.getId());
            }
        } catch (Exception e) {
            log.warn("群回答发布异常（补偿核对后重发） taskId={}", task.getId(), e);
        }
    }

    /**
     * 发布补偿（R3 扩展）：覆盖两类卡住窗口——
     * A. publishStatus=PENDING 超 60s：按「回复是否已落库」决定补状态或重发（既有）；
     * B. 任务已 SUCCEEDED 但 publishStatus 为空（回调落库与发布意图创建之间崩溃）：
     *    补建发布意图并发布；无可发布内容置 SKIPPED 终态。
     */
    @Scheduled(fixedDelayString = "${assistant.ai.publishRescanMs:30000}")
    public void compensateUnpublishedAnswers() {
        try {
            // R0-1：阈值用 DB 时钟（NOW(3)）——updated_at 由 DEFAULT CURRENT_TIMESTAMP
            // 按 DB 会话时区写 literal；JVM/容器时区（132 容器曾为 UTC）参与比较会晚
            // 8 小时命中。DB 时钟对 DB 字面量，UTC 与 Asia/Shanghai 容器配置下同一
            // 时刻判断一致（后台统计/过期判断复用该约定）。
            List<AssistantTask> stuck = taskMapper.selectList(
                    new com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper<AssistantTask>()
                            .apply("updated_at < NOW(3) - INTERVAL 60 SECOND")
                            .and(w -> w.eq(AssistantTask::getPublishStatus, "PENDING")
                                    .or(w2 -> w2.eq(AssistantTask::getStatus, AssistantTask.STATUS_SUCCEEDED)
                                            .eq(AssistantTask::getMode, AssistantTask.CHAT_MODE_GROUP_PUBLIC)
                                            .isNull(AssistantTask::getPublishStatus)))
                            .last("LIMIT 20"));
            for (AssistantTask task : stuck) {
                // F03：两种补偿窗口发布前一律复核当前授权与发起人资格（→ SKIPPED）
                var grant = groupPublishAllowed(task);
                if (grant == null) {
                    markSkipped(task, task.getPublishMsgId() == null ? null : "PENDING");
                    continue;
                }
                if (task.getPublishMsgId() == null) {
                    if (task.getPublishStatus() == null) {
                        // R3：意图缺失窗口——补建意图并发布（publishGroupAnswer 内 isNull 并发安全）
                        publishGroupAnswer(task);
                    }
                    continue;
                }
                if (!citationsStillVisible(task, grant)) {
                    // F03：PENDING 重发前来源已撤回/越界 → SKIPPED（不重发过期文本）
                    markSkipped(task, "PENDING");
                    continue;
                }
                if (replyAlreadySaved(task.getChatId(), task.getPublishMsgId())) {
                    // 崩溃窗口：发布成功但状态未写回 → 只补状态，不重发（不产生第二次未读）
                    taskMapper.update(null, new LambdaUpdateWrapper<AssistantTask>()
                            .eq(AssistantTask::getId, task.getId())
                            .set(AssistantTask::getPublishStatus, "PUBLISHED"));
                    continue;
                }
                JsonNode result = readResult(task);
                String answer = result == null ? "" : buildAnswerText(result);
                if (answer.isBlank()) {
                    taskMapper.update(null, new LambdaUpdateWrapper<AssistantTask>()
                            .eq(AssistantTask::getId, task.getId())
                            .eq(AssistantTask::getPublishStatus, "PENDING")
                            .set(AssistantTask::getPublishStatus, "SKIPPED"));
                    continue;
                }
                doPublish(task, aiConfig.getBotUserId(), task.getPublishMsgId(), answer);
            }
        } catch (Exception e) {
            log.warn("群回答发布补偿异常", e);
        }
    }

    private boolean replyAlreadySaved(String chatId, String replyMsgId) {
        try {
            Query query = new Query(Criteria.where("chatId").is(chatId)
                    .and("msgId").is(replyMsgId));
            return mongoTemplate.count(query, ImGroupMsgRecordMongo.class) > 0;
        } catch (Exception e) {
            return false;
        }
    }

    private JsonNode readResult(AssistantTask task) {
        try {
            return task.getResultJson() == null ? null : MAPPER.readTree(task.getResultJson());
        } catch (Exception e) {
            return null;
        }
    }

    private String buildAnswerText(JsonNode result) {
        String body = buildBodyText(result);
        if (body.isBlank()) {
            return "";
        }
        StringBuilder sb = new StringBuilder(body);
        JsonNode citations = result == null ? null : result.path("citations");
        if (citations != null && citations.isArray() && citations.size() > 0) {
            StringBuilder refs = new StringBuilder("\n\n依据：");
            for (JsonNode c : citations) {
                refs.append(" ").append(humanCitation(c)).append("；");
            }
            sb.append(refs, 0, refs.length() - 1); // 去掉末尾分号
        }
        return sb.toString();
    }

    /** 纯正文（不含文字版依据行）：优先展示版正文，旧任务回退 answer；剥 markdown */
    private String buildBodyText(JsonNode result) {
        if (result == null) {
            return "";
        }
        String answer = result.path("answer_display").asText("");
        if (answer.isBlank()) {
            answer = result.path("answer").asText("");
        }
        return answer.isBlank() ? "" : plainChatText(answer.trim());
    }

    /**
     * M2 AI 回答卡 content：{"text":"正文","citations":[{msgId,summary,nickname,
     * day,msgCreateTime}...],"fallback":"现状全文"}。citations 供新端渲染逐条可点
     * pill；fallback 供纯文本形态（老端识别不了 21 时的语义兜底）。来源人话素材
     * 缺失的引用（旧任务）照常入列，day 为空串由客户端省略日期展示。
     */
    String buildAiAnswerCardContent(JsonNode result, String fallbackText) {
        Map<String, Object> card = new java.util.LinkedHashMap<>();
        card.put("text", buildBodyText(result));
        List<Map<String, Object>> cites = new java.util.ArrayList<>();
        JsonNode citations = result == null ? null : result.path("citations");
        if (citations != null && citations.isArray()) {
            for (JsonNode c : citations) {
                String mid = c.path("msgId").asText("");
                if (mid.isBlank()) {
                    continue;
                }
                Map<String, Object> item = new java.util.LinkedHashMap<>();
                item.put("msgId", mid);
                item.put("summary", c.path("summary").asText(""));
                item.put("nickname", c.path("fromNickname").asText(""));
                long ts = c.path("msgCreateTime").asLong(0);
                item.put("msgCreateTime", ts);
                item.put("day", humanDay(ts));
                cites.add(item);
            }
        }
        card.put("citations", cites);
        card.put("fallback", fallbackText == null ? "" : fallbackText);
        return JSONUtil.toJsonStr(card);
    }

    /** 引用日期人话化（东八）：「10月3日」；无时间返回空串 */
    private static String humanDay(long ts) {
        if (ts <= 0) {
            return "";
        }
        java.time.LocalDate day = java.time.LocalDateTime
                .ofInstant(java.time.Instant.ofEpochMilli(ts), DISPLAY_TZ).toLocalDate();
        return day.getMonthValue() + "月" + day.getDayOfMonth() + "日";
    }

    /** 展示时区：群内日期按东八渲染（部署受众口径；容器时区多为 UTC，不可依赖——R0-1 同款教训） */
    private static final java.time.ZoneOffset DISPLAY_TZ = java.time.ZoneOffset.ofHours(8);

    /** 引用人话化：「10月3日 小周「人均预算120」」；人话素材缺失（旧任务）回退 [msg:ID] */
    private String humanCitation(JsonNode c) {
        String nick = c.path("fromNickname").asText("");
        String summary = c.path("summary").asText("");
        long ts = c.path("msgCreateTime").asLong(0);
        if (nick.isBlank() || summary.isBlank() || ts <= 0) {
            return "[msg:" + c.path("msgId").asText("") + "]";
        }
        java.time.LocalDate day = java.time.LocalDateTime
                .ofInstant(java.time.Instant.ofEpochMilli(ts), DISPLAY_TZ).toLocalDate();
        return day.getMonthValue() + "月" + day.getDayOfMonth() + "日 " + nick + "「" + summary + "」";
    }

    /** 群内纯文本净化：剥离常见 markdown 标记（行首标题井号、成对星号粗体、
     * 行首列表符、行内代码反引号），保留换行。 */
    static String plainChatText(String text) {
        String t = text.replaceAll("(?m)^#{1,6}\\s+", "");
        t = t.replaceAll("\\*\\*([^*\\n]+)\\*\\*", "$1");
        t = t.replaceAll("(?m)^\\s*[-*]\\s+", "· ");
        t = t.replace("`", "");
        return t;
    }
}
