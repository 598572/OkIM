package com.xzll.business.service;

import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.entity.mysql.AssistantTask;
import com.xzll.business.service.impl.ImC2CMsgRecordMongoServiceImpl;
import com.xzll.business.service.impl.ImGroupMsgRecordMongoServiceImpl;
import com.xzll.common.util.ChatIdUtils;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.apache.commons.lang3.StringUtils;
import org.springframework.data.domain.Sort;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Criteria;
import org.springframework.data.mongodb.core.query.Query;
import org.springframework.stereotype.Component;

import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * 助手消息读取器：供内部接口按「任务边界」分页读取授权原文。
 *
 * 权限规则（开发方案 §5.3/§7.1）：
 * - 请求必须绑定任务，会话与范围从任务恢复，本读取器不接受自选会话；
 * - 遵守个人清空历史水位（clearTime，仅清自己视角）；
 * - 只返回未撤回的文本消息；上界取任务受理时的消息快照。
 */
@Slf4j
@Component
public class AssistantMessageReader {

    /** C2C chatId 真实格式为 4 段 {bizType}-1-{small}-{big}（SDK 与服务端生成器一致），
     *  群聊为 3 段 {bizType}-2-{groupId}；判定统一交给 ChatIdUtils，禁止自造正则。 */
    @Resource
    private MongoTemplate mongoTemplate;

    @Resource
    private ImC2CMsgRecordMongoServiceImpl c2CMsgRecordService;

    @Resource
    private ImGroupMsgRecordMongoServiceImpl groupMsgRecordService;

    @Resource
    private ConversationSettingsService conversationSettingsService;

    @Resource
    private GroupMemberService groupMemberService;

    @Resource
    private com.xzll.business.service.impl.AssistantScopeService scopeService;

    @Resource
    private com.xzll.business.mapper.ImUserMapper imUserMapper;

    /** M3 scope=ALL（chatId 空白）：跨会话聚合检索。 */
    private boolean isScopeAll(AssistantTask task) {
        return StringUtils.isBlank(task.getChatId());
    }

    /** scope=ALL 的授权集合（现算，与 dispatch 共用 AssistantScopeService）；空=授权失效统一拒绝。 */
    private List<com.xzll.business.service.impl.AssistantScopeService.AuthorizedChat> scopeChats(AssistantTask task) {
        var chats = scopeService.authorizedChats(task.getUserId());
        if (chats.isEmpty()) {
            throw new IllegalStateException("用户暂无可跨会话检索的授权，授权失效");
        }
        return chats;
    }

    /** scope=ALL 单会话生效起点 = max(rangeStart, 授权下界, 清空水位+1)。 */
    private long scopeStart(AssistantTask task,
                            com.xzll.business.service.impl.AssistantScopeService.AuthorizedChat chat) {
        long start = Math.max(task.getRangeStartMs(), chat.visibleFromMs());
        Long clearTime = conversationSettingsService.getClearTime(task.getUserId(), chat.chatId());
        if (clearTime != null && clearTime + 1 > start) {
            start = clearTime + 1;
        }
        return start;
    }

    /** scope=ALL 每会话生效起点表（chatId→start）；CHAT 模式返回 null（走单会话边界）。 */
    private Map<String, Long> scopeStartMap(AssistantTask task) {
        if (!isScopeAll(task)) {
            return null;
        }
        Map<String, Long> m = new HashMap<>();
        for (var c : scopeChats(task)) {
            m.put(c.chatId(), scopeStart(task, c));
        }
        return m;
    }

    /** 集合选择：CHAT 按会话类型选单集合；scope=ALL 跨单聊/群聊两集合查询后合并。 */
    private List<?> findAcrossChats(Query query, boolean groupChat, AssistantTask task) {
        if (!isScopeAll(task)) {
            return groupChat
                    ? mongoTemplate.find(query, ImGroupMsgRecordMongo.class)
                    : mongoTemplate.find(query, ImC2CMsgRecordMongo.class);
        }
        List<Object> merged = new java.util.ArrayList<>();
        merged.addAll(mongoTemplate.find(query, ImC2CMsgRecordMongo.class));
        merged.addAll(mongoTemplate.find(query, ImGroupMsgRecordMongo.class));
        return merged;
    }

    public boolean isGroupChat(String chatId) {
        return ChatIdUtils.isGroupChat(chatId);
    }

    /** 任务受理时刻的最新消息上界（时间,msgId）；会话为空返回 null。 */
    public long[] latestMessageRef(String chatId, boolean groupChat) {
        Query query = new Query(Criteria.where("chatId").is(chatId))
                .with(Sort.by(Sort.Direction.DESC, "msgCreateTime", "msgId"))
                .limit(1);
        if (groupChat) {
            ImGroupMsgRecordMongo msg = mongoTemplate.findOne(query, ImGroupMsgRecordMongo.class);
            return msg == null ? null
                    : new long[]{msg.getMsgCreateTime(), Long.parseLong(msg.getMsgId())};
        }
        ImC2CMsgRecordMongo msg = mongoTemplate.findOne(query, ImC2CMsgRecordMongo.class);
        return msg == null ? null
                : new long[]{msg.getMsgCreateTime(), Long.parseLong(msg.getMsgId())};
    }

    /** 取数结果：messages（升序文本消息）+ hasMore。 */
    public static class PageResult {
        public final List<Map<String, Object>> messages;
        public final boolean hasMore;

        public PageResult(List<Map<String, Object>> messages, boolean hasMore) {
            this.messages = messages;
            this.hasMore = hasMore;
        }
    }

    /**
     * 统一任务边界解析（R1 返工）：生效范围起点 = max(rangeStart, 清空水位+1)。
     *
     * @return [effectiveStart, effectiveEnd)
     */
    public long[] resolveBounds(AssistantTask task) {
        long start = task.getRangeStartMs();
        long end = task.getRangeEndMs();
        Long clearTime = conversationSettingsService.getClearTime(task.getUserId(), task.getChatId());
        if (clearTime != null && clearTime + 1 > start) {
            start = clearTime + 1;
        }
        return new long[]{start, end};
    }

    /**
     * 统一可见性条件（R1 返工）：会话 + 生效范围 + 撤回过滤 + 任务上界。
     * 四条读取路径（fetchPage/keywordSearch/readByMsgIds/readContext）共用，
     * 保证"范围外/启用前/上界后/已撤回"在任一路径都不可读。
     */
    private Criteria visibleWithinTask(AssistantTask task, long effectiveStart, long effectiveEnd) {
        Criteria criteria;
        if (isScopeAll(task)) {
            // M3：chatId 按授权集合 IN 语义展开——每会话各自叠加生效起点
            // （rangeStart / 授权下界 / 个人清空水位），退出任一授权即刻不可读
            criteria = new Criteria().orOperator(scopeChats(task).stream()
                    .map(c -> Criteria.where("chatId").is(c.chatId())
                            .and("msgCreateTime").gte(scopeStart(task, c)).lt(effectiveEnd))
                    .toArray(Criteria[]::new));
        } else {
            criteria = Criteria.where("chatId").is(task.getChatId())
                    .and("msgCreateTime").gte(effectiveStart).lt(effectiveEnd);
        }
        criteria = criteria.andOperator(new Criteria().orOperator(
                Criteria.where("withdrawFlag").is(0),
                Criteria.where("withdrawFlag").exists(false)));
        if (task.getUpperBoundTimeMs() != null) {
            criteria = new Criteria().andOperator(criteria, new Criteria().orOperator(
                    Criteria.where("msgCreateTime").lt(task.getUpperBoundTimeMs()),
                    Criteria.where("msgCreateTime").is(task.getUpperBoundTimeMs())
                            .and("msgId").lte(task.getUpperBoundMsgId())));
        }
        return criteria;
    }

    /** 目标消息的内存边界复核（纵深防御：即便查询条件遗漏也不返回越界消息）。 */
    private boolean withinBounds(AssistantTask task, Map<String, Object> slim, long effectiveStart, long effectiveEnd) {
        return withinBounds(task, slim, effectiveStart, effectiveEnd, null);
    }

    /** 同上；scopeStarts 非 null 表示 scope=ALL——按消息所属会话的生效起点复核。 */
    private boolean withinBounds(AssistantTask task, Map<String, Object> slim,
                                 long effectiveStart, long effectiveEnd,
                                 Map<String, Long> scopeStarts) {
        long t = ((Number) slim.getOrDefault("msgCreateTime", 0)).longValue();
        if (scopeStarts != null) {
            Long s = scopeStarts.get(String.valueOf(slim.getOrDefault("chatId", "")));
            return s != null && t >= s && t < effectiveEnd;
        }
        if (t < effectiveStart || t >= effectiveEnd) {
            return false;
        }
        if (task.getUpperBoundTimeMs() != null) {
            long upperT = task.getUpperBoundTimeMs();
            long upperMsg;
            try {
                upperMsg = Long.parseLong(task.getUpperBoundMsgId());
            } catch (NumberFormatException e) {
                return false;
            }
            long msgId;
            try {
                msgId = Long.parseLong(String.valueOf(slim.get("msgId")));
            } catch (NumberFormatException e) {
                return false;
            }
            if (t > upperT || (t == upperT && msgId > upperMsg)) {
                return false;
            }
        }
        return true;
    }

    /**
     * 按任务边界分页读取。cursor 传 null 表示从范围起点开始；升序（旧→新）。
     *
     * @return PageResult；越权（退群等）抛 IllegalStateException，由上层转为拒绝。
     */
    public PageResult fetchPage(AssistantTask task, Long cursorTimeMs, String cursorMsgId, int limit) {
        ensureAuthorized(task);
        String chatId = task.getChatId();
        boolean groupChat = isGroupChat(chatId);

        long[] bounds = resolveBounds(task);
        long start = bounds[0];
        long end = bounds[1];
        if (start >= end) {
            return new PageResult(List.of(), false);
        }

        Criteria criteria = visibleWithinTask(task, start, end);
        if (cursorTimeMs != null) {
            criteria = new Criteria().andOperator(criteria, new Criteria().orOperator(
                    Criteria.where("msgCreateTime").gt(cursorTimeMs),
                    Criteria.where("msgCreateTime").is(cursorTimeMs)
                            .and("msgId").gt(cursorMsgId)));
        }

        Query query = new Query(criteria)
                .with(Sort.by(Sort.Direction.ASC, "msgCreateTime", "msgId"))
                .limit(Math.min(Math.max(limit, 1), 200) + 1);

        List<?> docs = findAcrossChats(query, groupChat, task);
        boolean hasMore = docs.size() > limit;
        List<?> page = hasMore ? docs.subList(0, limit) : docs;
        List<Map<String, Object>> messages = fillNicknames(
                page.stream().map(this::toSlimMap).collect(java.util.stream.Collectors.toList()));
        return new PageResult(messages, hasMore);
    }

    /**
     * 昵称回源（round-5 打磨）：C2C 消息 Mongo 不存发送者昵称——跨会话引用
     * pill 会向用户展示裸 userId。统一在 slim map 组装后批量查 im_user 补齐
     * （userFullName 优先）；已有昵称（群消息）不覆盖。批量一次查询，避免 N+1。
     */
    private List<Map<String, Object>> fillNicknames(List<Map<String, Object>> messages) {
        if (messages.isEmpty()) {
            return messages;
        }
        List<String> missing = messages.stream()
                .filter(m -> m.get("fromNickname") == null || String.valueOf(m.get("fromNickname")).isBlank())
                .map(m -> String.valueOf(m.get("fromUserId")))
                .filter(id -> !id.isBlank())
                .distinct()
                .toList();
        if (missing.isEmpty()) {
            return messages;
        }
        Map<String, com.xzll.common.pojo.entity.ImUserDO> users = imUserMapper.selectList(
                new com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper<com.xzll.common.pojo.entity.ImUserDO>()
                        .in(com.xzll.common.pojo.entity.ImUserDO::getUserId, missing))
                .stream()
                .collect(java.util.stream.Collectors.toMap(
                        com.xzll.common.pojo.entity.ImUserDO::getUserId, u -> u, (a, b) -> a));
        for (Map<String, Object> m : messages) {
            if (m.get("fromNickname") != null && !String.valueOf(m.get("fromNickname")).isBlank()) {
                continue;
            }
            var u = users.get(String.valueOf(m.get("fromUserId")));
            String nickname = u == null ? null
                    : (u.getUserFullName() != null && !u.getUserFullName().isBlank() ? u.getUserFullName()
                            : (u.getUserName() != null && !u.getUserName().isBlank() ? u.getUserName() : null));
            m.put("fromNickname", nickname != null ? nickname
                    : String.valueOf(m.get("fromUserId")));
        }
        return messages;
    }

    /** 精简映射：Python 只需要渲染与登记所需字段（msgFormat=1 为文本）；chatId 供跨会话引用回跳。 */
    private Map<String, Object> toSlimMap(Object doc) {
        Map<String, Object> m = new HashMap<>();
        if (doc instanceof ImC2CMsgRecordMongo c2c) {
            m.put("chatId", c2c.getChatId());
            m.put("msgId", c2c.getMsgId());
            m.put("fromUserId", c2c.getFromUserId());
            m.put("msgContent", c2c.getMsgContent());
            m.put("msgFormat", c2c.getMsgFormat());
            m.put("msgCreateTime", c2c.getMsgCreateTime());
            m.put("withdrawFlag", c2c.getWithdrawFlag());
        } else if (doc instanceof ImGroupMsgRecordMongo group) {
            m.put("chatId", group.getChatId());
            m.put("msgId", group.getMsgId());
            m.put("fromUserId", group.getFromUserId());
            m.put("fromNickname", group.getFromNickname());
            m.put("msgContent", group.getMsgContent());
            m.put("msgFormat", group.getMsgFormat());
            m.put("msgCreateTime", group.getMsgCreateTime());
            m.put("withdrawFlag", group.getWithdrawFlag());
        }
        return m;
    }

    /** 执行期授权复核（退群/被移出群后所有取数路径一律拒绝）。 */
    private void ensureAuthorized(AssistantTask task) {
        if (isScopeAll(task)) {
            scopeChats(task); // 空集合=授权失效
            return;
        }
        if (isGroupChat(task.getChatId())) {
            String groupId = ChatIdUtils.extractGroupIdFromChatId(task.getChatId());
            List<String> groupIds = groupMemberService.selectGroupIdsByUserId(task.getUserId());
            if (groupId == null || groupIds == null || !groupIds.contains(groupId)) {
                throw new IllegalStateException("用户已不在该群，授权失效");
            }
        } else if (!ChatIdUtils.isUserAuthorizedForChat(task.getUserId(), task.getChatId())) {
            throw new IllegalStateException("用户无权访问该会话");
        }
    }

    /** 仅用于任务创建时校验会话类型与用户参与资格（C2C 参与者 / 群成员）。 */
    public boolean userCanAccessChat(String userId, String chatId) {
        if (StringUtils.isBlank(chatId)) {
            return false;
        }
        if (isGroupChat(chatId)) {
            String groupId = ChatIdUtils.extractGroupIdFromChatId(chatId);
            if (StringUtils.isBlank(groupId)) {
                return false;
            }
            List<String> groupIds = groupMemberService.selectGroupIdsByUserId(userId);
            return groupIds != null && groupIds.contains(groupId);
        }
        return ChatIdUtils.isUserAuthorizedForChat(userId, chatId);
    }

    /**
     * 任务边界内的关键词检索（B 批问答的关键词通道）。
     * 与 {@link #fetchPage} 同一套边界（会话/范围/撤回/清空水位/上界），
     * 关键词转义后做正则包含匹配；返回精简字段，最多 limit 条。
     */
    public List<Map<String, Object>> keywordSearch(AssistantTask task, String keyword, int limit) {
        if (StringUtils.isBlank(keyword)) {
            return List.of();
        }
        ensureAuthorized(task);
        String chatId = task.getChatId();
        boolean groupChat = isGroupChat(chatId);
        long[] bounds = resolveBounds(task);
        long start = bounds[0];
        long end = bounds[1];
        if (start >= end) {
            return List.of();
        }
        // 多词查询按空白切词做 OR 检索（如"包车 订"），单词退化为包含匹配
        String[] terms = keyword.trim().split("\\s+");
        StringBuilder alternation = new StringBuilder();
        for (String term : terms) {
            if (term.isBlank()) {
                continue;
            }
            if (alternation.length() > 0) {
                alternation.append('|');
            }
            alternation.append(java.util.regex.Pattern.quote(term));
        }
        // R1：与 fetchPage 同一边界（含此前缺失的任务上界）
        Criteria criteria = new Criteria().andOperator(
                visibleWithinTask(task, start, end),
                Criteria.where("msgContent").regex(alternation.toString(), "i"));
        Query query = new Query(criteria)
                .with(Sort.by(Sort.Direction.ASC, "msgCreateTime", "msgId"))
                .limit(Math.min(Math.max(limit, 1), 50));
        List<?> docs = findAcrossChats(query, groupChat, task);
        return fillNicknames(docs.stream().map(this::toSlimMap).collect(java.util.stream.Collectors.toList()));
    }

    /** 按 msgId 集合读取原文（B 批问答：候选原文与引用复核）。越界/已撤回的 ID 不返回。 */
    public List<Map<String, Object>> readByMsgIds(AssistantTask task, List<String> msgIds) {
        if (msgIds == null || msgIds.isEmpty()) {
            return List.of();
        }
        ensureAuthorized(task);
        if (msgIds.size() > 50) {
            msgIds = msgIds.subList(0, 50);
        }
        String chatId = task.getChatId();
        boolean groupChat = isGroupChat(chatId);
        long[] bounds = resolveBounds(task);
        long start = bounds[0];
        long end = bounds[1];
        if (start >= end) {
            return List.of();
        }
        // R1：与 fetchPage 同一边界（含此前缺失的任务上界）；撤回在查询中过滤
        Criteria criteria = new Criteria().andOperator(
                visibleWithinTask(task, start, end),
                Criteria.where("msgId").in(msgIds));
        Query query = new Query(criteria);
        List<?> docs = findAcrossChats(query, groupChat, task);
        Map<String, Long> scopeStarts = scopeStartMap(task);
        return fillNicknames(docs.stream().map(this::toSlimMap)
                // 内存复核兜底（与查询同边界；scope=ALL 按会话各自起点）
                .filter(m -> withinBounds(task, m, start, end, scopeStarts))
                .collect(java.util.stream.Collectors.toList()));
    }

    /**
     * 按消息ID读取相邻上下文（B 批问答工具 read_message_context）。
     * R1：目标消息与邻接窗口都走统一任务边界（范围/水位/撤回/上界）；
     * 目标越界时返回空（纵深防御：查询过滤之外再加内存复核）。
     */
    public Map<String, Object> readContext(AssistantTask task, String msgId, int before, int after) {
        ensureAuthorized(task);
        boolean groupChat = isGroupChat(task.getChatId());
        long[] bounds = resolveBounds(task);
        long start = bounds[0];
        long end = bounds[1];
        if (start >= end) {
            return Map.of("target", Map.of(), "neighbors", List.of());
        }
        // 目标消息：统一边界 + msgId（先查可见，再内存复核）
        Criteria target = new Criteria().andOperator(
                visibleWithinTask(task, start, end),
                Criteria.where("msgId").is(msgId));
        Query targetQuery = new Query(target).limit(1);
        List<?> found = findAcrossChats(targetQuery, groupChat, task);
        if (found.isEmpty()) {
            return Map.of("target", Map.of(), "neighbors", List.of());
        }
        Map<String, Object> targetMsg = toSlimMap(found.get(0));
        fillNicknames(List.of(targetMsg));
        Map<String, Long> scopeStarts = scopeStartMap(task);
        if (!withinBounds(task, targetMsg, start, end, scopeStarts)) {
            // 纵深防御：查询条件遗漏时内存复核兜底（R1 针对性测试覆盖）
            return Map.of("target", Map.of(), "neighbors", List.of());
        }
        long center = ((Number) targetMsg.getOrDefault("msgCreateTime", 0)).longValue();

        // 邻接取数复用统一边界（时间窗近似：前后各 before/after 条）
        List<Map<String, Object>> neighbors = new java.util.ArrayList<>();
        neighbors.addAll(window(task, center, start, end, true,
                Math.min(Math.max(before, 0), 10), groupChat, scopeStarts));
        neighbors.addAll(window(task, center, start, end, false,
                Math.min(Math.max(after, 0), 10), groupChat, scopeStarts));
        return Map.of("target", targetMsg, "neighbors", neighbors);
    }

    private List<Map<String, Object>> window(AssistantTask task, long centerMs,
                                             long effectiveStart, long effectiveEnd,
                                             boolean older, int count, boolean groupChat,
                                             Map<String, Long> scopeStarts) {
        if (count == 0) {
            return List.of();
        }
        Criteria c = Criteria.where("msgCreateTime");
        c = older ? c.lt(centerMs) : c.gt(centerMs);
        // R1：窗口与主查询同一边界（范围/水位/上界/撤回）
        Query q = new Query(new Criteria().andOperator(
                        visibleWithinTask(task, effectiveStart, effectiveEnd), c))
                .with(older ? Sort.by(Sort.Direction.DESC, "msgCreateTime", "msgId")
                        : Sort.by(Sort.Direction.ASC, "msgCreateTime", "msgId"))
                .limit(count);
        List<?> docs = findAcrossChats(q, groupChat, task);
        return fillNicknames(docs.stream().map(this::toSlimMap)
                .filter(m -> withinBounds(task, m, effectiveStart, effectiveEnd, scopeStarts))
                .collect(java.util.stream.Collectors.toList()));
    }
}
