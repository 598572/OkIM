package com.xzll.business.service.impl;

import cn.hutool.json.JSONObject;
import cn.hutool.json.JSONUtil;
import com.xzll.business.service.ChatListService;
import com.xzll.business.service.UnreadCountService;
import com.xzll.common.utils.ChatFieldOptimizer;
import com.xzll.common.utils.CompressionUtil;
import com.xzll.common.utils.RedissonUtils;
import lombok.extern.slf4j.Slf4j;
import org.redisson.api.RMap;
import org.redisson.api.RedissonClient;
import org.redisson.client.codec.StringCodec;
import org.springframework.stereotype.Service;

import jakarta.annotation.Resource;
import java.util.HashMap;
import java.util.Map;

/**
 * 会话列表管理服务实现（V3 增强版：时间戳防护）
 * 
 * @Author: hzz
 * @Date: 2025/11/19
 * @Description: 保留压缩 + 未读数独立存储 + 时间戳防护，解决原子性问题
 * 
 * Redis结构：
 * chat:list:{userId} = {
 *   "{chatId}:meta": "压缩的JSON(msgId,time,from)",  
 *   "{chatId}:unread": "5",         // 未读数（HINCRBY原子操作）
 *   "{chatId}:clear_ts": "1700366400000"  // 最后清零时间戳
 * }
 * 
 * 原子性保证：
 * 1. 未读数递增使用 HINCRBY（完全原子）
 * 2. 清零时记录时间戳
 * 3. 递增时检查消息时间 > 清零时间，防止清零后旧消息递增
 */
@Slf4j
@Service
public class ChatListServiceImpl implements ChatListService {
    
    @Resource
    private RedissonUtils redissonUtils;
    
    @Resource
    private RedissonClient redissonClient;
    
    @Resource
    private UnreadCountService unreadCountService;
    
    private static final String CHAT_LIST_KEY_PREFIX = "chat:list:";
    private static final String META_SUFFIX = ":meta";
    private static final String UNREAD_SUFFIX = ":unread";
    private static final String CLEAR_TS_SUFFIX = ":clear_ts";  // 清零时间戳
    // ch08批B1(R04)：摘要时间戳裸字段（Lua 内数值比较用，LZ4 压缩值 Lua 无法解压比较）
    private static final String META_TS_SUFFIX = ":meta_ts";
    // ch08批B1(R04)：未读去重游标——同一 msgId 只递增一次（MQ 重放/多事件重复更新幂等）
    private static final String LAST_MSG_SUFFIX = ":lastmsg";

    /**
     * ch08批B1(R04)/批D(P02)：单 Lua 原子完成原 3 次 RTT 的全部逻辑：
     * msgId 去重（重复消息全跳过）→ clear_ts 防护（旧消息不递增未读）→
     * 摘要只在更新时间戳更新时覆盖（防旧消息回写摘要）→ 条件递增未读。
     * KEYS[1]=chat:list:{userId}
     * ARGV: [1]clearTsField [2]metaTsField [3]metaField [4]metaValue(Java 侧已压缩)
     *       [5]unreadField [6]lastMsgField [7]msgId [8]timestamp [9]incrFlag(1=递增未读 0=仅更新摘要)
     * 返回 {writtenFlag, newUnread}（newUnread=-1 表示未递增）
     */
    /**
     * v21：Lua 内部操作精简（8→4）——10K/s 实测 Redis 单实例被 Lua 调用数打满。
     * 变更：① 新旧判定用 lastmsg(雪花 msgId 定长字符串比较，时间有序) 替代 meta_ts 比对，
     * 砍掉 meta_ts 的 HGET+HSET；② 未读 HGET+HSET → 单次 HINCRBY；
     * ③ 摘要与 lastmsg 游标合并为一次多字段 HSET。
     * 内部序列：HGET lastmsg → [HGET clear_ts] → [HINCRBY unread] → HSET(:meta+:lastmsg)。
     * KEYS[1]=chat:list:{userId}
     * ARGV: [1]clearTsField [2]metaField [3]metaValue(压缩) [4]unreadField
     *       [5]lastmsgField [6]msgId [7]timestamp [8]unreadDelta(0=仅摘要)
     * 返回 {writtenFlag, newUnread}（newUnread=-1 表示未递增）
     */
    private static final String LUA_UPDATE_CHAT_META =
        "local ts = tonumber(ARGV[7]); " +
        "local lastMsg = redis.call('HGET', KEYS[1], ARGV[5]); " +
        "if lastMsg and #lastMsg > 0 then " +
        "  local a = ARGV[6]; local b = lastMsg; " +
        "  if #a < 19 then a = string.rep('0', 19 - #a) .. a; end " +
        "  if #b < 19 then b = string.rep('0', 19 - #b) .. b; end " +
        "  if a <= b then return {'0','-1'}; end " +
        "end; " +
        "local newUnread = -1; " +
        "local delta = tonumber(ARGV[8]) or 0; " +
        "if delta > 0 then " +
        "  local clearTs = redis.call('HGET', KEYS[1], ARGV[1]); " +
        "  if not (clearTs and ts <= tonumber(clearTs)) then " +
        "    newUnread = redis.call('HINCRBY', KEYS[1], ARGV[4], delta); " +
        "  end; " +
        "end; " +
        "redis.call('HSET', KEYS[1], ARGV[2], ARGV[3], ARGV[5], ARGV[6]); " +
        "return {'1', tostring(newUnread)};";
    
    /**
     * 更新会话列表元数据（ch08批B1(R04)：单 Lua 原子版）
     *
     * 原 3 次 RTT（HGET clear_ts → HSET meta → Lua HINCRBY unread）合并为 1 次 RTT，
     * 且新增：msgId 去重（MQ 重放不重复加未读）、摘要时间戳比较（旧消息不覆盖新摘要）。
     */
    @Override
    public void updateChatListMetadata(String userId, String chatId, String msgId, String fromUserId, long timestamp) {
        if (coalesceEnabled) {
            offerCoalesce(new com.xzll.business.service.ChatMetaUpdate(userId, chatId, msgId, fromUserId, timestamp, true));
            return;
        }
        execUpdateChatMetaLua(userId, chatId, msgId, fromUserId, timestamp, 1);
    }

    /** 入缓冲；缓冲满则退化为直写（删除绝不能丢的同款语义：降级不丢） */
    private void offerCoalesce(com.xzll.business.service.ChatMetaUpdate u) {
        if (coalesceBufferSize.incrementAndGet() > coalesceBufferCap) {
            coalesceBufferSize.decrementAndGet();
            execUpdateChatMetaLua(u.userId(), u.chatId(), u.msgId(), u.fromUserId(), u.timestamp(), u.incrUnread() ? 1 : 0);
            return;
        }
        coalesceBuffer.add(u);
    }

    private void execUpdateChatMetaLua(String userId, String chatId, String msgId, String fromUserId,
                                       long timestamp, int unreadDelta) {
        String redisKey = CHAT_LIST_KEY_PREFIX + userId;
        try {
            // 1. 构建元数据 JSON（含原始 chatId 用于反向查找）并压缩
            JSONObject metadata = new JSONObject();
            metadata.set("m", msgId);      // msgId
            metadata.set("t", timestamp);  // time
            metadata.set("f", fromUserId); // from
            metadata.set("c", chatId);     // 原始 chatId（用于 getAllChatListMetadata 反向查找）

            String compressedValue = CompressionUtil.compressToBase64(metadata.toString());

            // 2. 单 Lua 原子完成去重/防护/覆盖比较/未读递增（v21 精简布局）
            java.util.List<String> args = java.util.Arrays.asList(
                ChatFieldOptimizer.buildOptimizedField(chatId, CLEAR_TS_SUFFIX),
                ChatFieldOptimizer.buildOptimizedField(chatId, META_SUFFIX),
                compressedValue,
                ChatFieldOptimizer.buildOptimizedField(chatId, UNREAD_SUFFIX),
                ChatFieldOptimizer.buildOptimizedField(chatId, LAST_MSG_SUFFIX),
                msgId,
                String.valueOf(timestamp),
                String.valueOf(unreadDelta));
            java.util.List<String> r = redissonUtils.executeLuaScriptAsStringListUseStringCodec(
                LUA_UPDATE_CHAT_META, java.util.Collections.singletonList(redisKey), args.toArray());

            String newUnread = (r != null && r.size() > 1) ? r.get(1) : "-1";
            log.debug("更新会话列表元数据（Lua 原子版）, userId: {}, chatId: {}, msgId: {}, msgTs: {}, unreadDelta: {}, newUnread: {}",
                userId, chatId, msgId, timestamp, unreadDelta, newUnread);
        } catch (Exception e) {
            log.error("更新会话列表元数据失败, userId: {}, chatId: {}, msgId: {}", userId, chatId, msgId, e);
        }
    }

    /**
     * 只更新元数据，不递增未读数（用于旧消息 / 发送方会话列表更新）
     */
    @Override
    public void updateLastMessageOnly(String userId, String chatId, String msgId, String fromUserId, long timestamp) {
        if (coalesceEnabled) {
            offerCoalesce(new com.xzll.business.service.ChatMetaUpdate(userId, chatId, msgId, fromUserId, timestamp, false));
            return;
        }
        execUpdateChatMetaLua(userId, chatId, msgId, fromUserId, timestamp, 0);
    }

    // ===== v20：chat-meta 合并刷写（10K 实测教训：Redis 单实例被 Lua 调用数打满——
    // 每消息 收+发 2 次 chat-meta Lua × 67µs，10K/s ≈ 1.3s CPU/s。合并后按
    // (userId,chatId) 每窗口 1 次 Lua（未读按窗口增量 delta 递增），调用量 ÷10-20）=====

    /** nacos im.business.chatlist.coalesce-enabled，默认 false 保持旧行为；压测/高负载环境开启 */
    @org.springframework.beans.factory.annotation.Value("${im.business.chatlist.coalesce-enabled:false}")
    private boolean coalesceEnabled;

    @org.springframework.beans.factory.annotation.Value("${im.business.chatlist.coalesce-window-ms:50}")
    private long coalesceWindowMs;

    @org.springframework.beans.factory.annotation.Value("${im.business.chatlist.coalesce-buffer-cap:65536}")
    private int coalesceBufferCap;

    private final java.util.concurrent.ConcurrentLinkedQueue<com.xzll.business.service.ChatMetaUpdate> coalesceBuffer =
            new java.util.concurrent.ConcurrentLinkedQueue<>();
    private final java.util.concurrent.atomic.AtomicInteger coalesceBufferSize = new java.util.concurrent.atomic.AtomicInteger();
    private java.util.concurrent.ScheduledExecutorService coalesceFlusher;

    /** 合并中间态：(userId,chatId) 窗口内最新消息 + 未读增量 */
    record CoalescedMeta(String userId, String chatId, String msgId, String fromUserId,
                         long timestamp, int unreadDelta) {
    }

    /**
     * 纯函数：窗口内更新按 (userId,chatId) 合并——摘要取最新一条；未读增量=窗口内
     * incrUnread=true 的去重 msgId 数。供 flusher 与单测共用。
     */
    static java.util.LinkedHashMap<String, CoalescedMeta> coalesce(java.util.List<com.xzll.business.service.ChatMetaUpdate> updates) {
        java.util.LinkedHashMap<String, CoalescedMeta> merged = new java.util.LinkedHashMap<>();
        java.util.Map<String, java.util.HashSet<String>> incrMsgIds = new java.util.HashMap<>();
        for (com.xzll.business.service.ChatMetaUpdate u : updates) {
            String key = u.userId() + "\u0001" + u.chatId();
            CoalescedMeta cur = merged.get(key);
            if (cur == null) {
                merged.put(key, new CoalescedMeta(u.userId(), u.chatId(), u.msgId(), u.fromUserId(), u.timestamp(), 0));
            } else if (u.timestamp() >= cur.timestamp()) {
                merged.put(key, new CoalescedMeta(u.userId(), u.chatId(), u.msgId(), u.fromUserId(), u.timestamp(), cur.unreadDelta()));
            }
            if (u.incrUnread()) {
                incrMsgIds.computeIfAbsent(key, k -> new java.util.HashSet<>()).add(u.msgId());
            }
        }
        merged.replaceAll((k, v) -> {
            java.util.HashSet<String> ids = incrMsgIds.get(k);
            int delta = ids == null ? 0 : ids.size();
            return new CoalescedMeta(v.userId(), v.chatId(), v.msgId(), v.fromUserId(), v.timestamp(), delta);
        });
        return merged;
    }

    @jakarta.annotation.PostConstruct
    public void startCoalesceFlusher() {
        log.info("chat-meta 合并刷写配置: enabled={}, windowMs={}, cap={}", coalesceEnabled, coalesceWindowMs, coalesceBufferCap);
        if (!coalesceEnabled) {
            return;
        }
        coalesceFlusher = java.util.concurrent.Executors.newSingleThreadScheduledExecutor(r -> {
            Thread t = new Thread(r, "chat-meta-coalesce-flusher");
            t.setDaemon(true);
            return t;
        });
        coalesceFlusher.scheduleWithFixedDelay(this::flushCoalesceBufferSafe, coalesceWindowMs, coalesceWindowMs,
                java.util.concurrent.TimeUnit.MILLISECONDS);
        log.info("chat-meta 合并刷写已启动: windowMs={}, cap={}", coalesceWindowMs, coalesceBufferCap);
    }

    private void flushCoalesceBufferSafe() {
        try {
            flushCoalesceBuffer();
        } catch (Throwable t) {
            log.error("chat-meta 合并刷写异常（条目留在缓冲，下轮重试）", t);
        }
    }

    private void flushCoalesceBuffer() {
        int n = coalesceBufferSize.get();
        if (n <= 0) {
            return;
        }
        java.util.List<com.xzll.business.service.ChatMetaUpdate> drained = new java.util.ArrayList<>(n);
        for (int i = 0; i < n; i++) {
            com.xzll.business.service.ChatMetaUpdate u = coalesceBuffer.poll();
            if (u == null) {
                break;
            }
            drained.add(u);
        }
        if (drained.isEmpty()) {
            return;
        }
        coalesceBufferSize.addAndGet(-drained.size());
        java.util.LinkedHashMap<String, CoalescedMeta> merged = coalesce(drained);
        try {
            java.util.List<com.xzll.common.utils.RedissonUtils.LuaScriptTask> tasks =
                    new java.util.ArrayList<>(merged.size());
            for (CoalescedMeta m : merged.values()) {
                JSONObject metadata = new JSONObject();
                metadata.set("m", m.msgId());
                metadata.set("t", m.timestamp());
                metadata.set("f", m.fromUserId());
                metadata.set("c", m.chatId());
                String compressedValue = CompressionUtil.compressToBase64(metadata.toString());
                String redisKey = CHAT_LIST_KEY_PREFIX + m.userId();
                tasks.add(new com.xzll.common.utils.RedissonUtils.LuaScriptTask(
                        LUA_UPDATE_CHAT_META,
                        java.util.Collections.singletonList(redisKey),
                        ChatFieldOptimizer.buildOptimizedField(m.chatId(), CLEAR_TS_SUFFIX),
                        ChatFieldOptimizer.buildOptimizedField(m.chatId(), META_SUFFIX),
                        compressedValue,
                        ChatFieldOptimizer.buildOptimizedField(m.chatId(), UNREAD_SUFFIX),
                        ChatFieldOptimizer.buildOptimizedField(m.chatId(), LAST_MSG_SUFFIX),
                        m.msgId(),
                        String.valueOf(m.timestamp()),
                        String.valueOf(m.unreadDelta())));
            }
            redissonUtils.executeLuaScriptsBatchMulti(tasks);
        } catch (Exception e) {
            // 合并刷写失败：逐条降级（语义与旧路径一致，绝不丢未读/摘要）
            log.error("chat-meta 合并刷写失败({}组)，降级逐条同步", merged.size(), e);
            for (CoalescedMeta m : merged.values()) {
                execUpdateChatMetaLua(m.userId(), m.chatId(), m.msgId(), m.fromUserId(), m.timestamp(), m.unreadDelta());
            }
        }
    }

    @jakarta.annotation.PreDestroy
    void shutdownCoalesceFlusher() {
        if (coalesceFlusher != null) {
            coalesceFlusher.shutdown();
            flushCoalesceBufferSafe();
            coalesceFlusher.shutdownNow();
        }
    }

    
    /**
     * ch08批D(P04)：批量元数据更新——N 个离线成员 × 1 次 RTT/人 → 1 次 RBatch 往返。
     * 复用与单发完全相同的原子 Lua（msgId 去重/clear_ts 防护/摘要时间戳比较语义一致）。
     */
    @Override
    public void batchUpdateChatListMetadata(java.util.List<com.xzll.business.service.ChatMetaUpdate> updates) {
        if (updates == null || updates.isEmpty()) {
            return;
        }
        try {
            java.util.List<com.xzll.common.utils.RedissonUtils.LuaScriptTask> tasks = new java.util.ArrayList<>(updates.size());
            for (com.xzll.business.service.ChatMetaUpdate u : updates) {
                String redisKey = CHAT_LIST_KEY_PREFIX + u.userId();
                JSONObject metadata = new JSONObject();
                metadata.set("m", u.msgId());
                metadata.set("t", u.timestamp());
                metadata.set("f", u.fromUserId());
                metadata.set("c", u.chatId());
                String compressedValue = CompressionUtil.compressToBase64(metadata.toString());
                tasks.add(new com.xzll.common.utils.RedissonUtils.LuaScriptTask(
                    LUA_UPDATE_CHAT_META,
                    java.util.Collections.singletonList(redisKey),
                    ChatFieldOptimizer.buildOptimizedField(u.chatId(), CLEAR_TS_SUFFIX),
                    ChatFieldOptimizer.buildOptimizedField(u.chatId(), META_SUFFIX),
                    compressedValue,
                    ChatFieldOptimizer.buildOptimizedField(u.chatId(), UNREAD_SUFFIX),
                    ChatFieldOptimizer.buildOptimizedField(u.chatId(), LAST_MSG_SUFFIX),
                    u.msgId(),
                    String.valueOf(u.timestamp()),
                    u.incrUnread() ? "1" : "0"));
            }
            redissonUtils.executeLuaScriptsBatchMulti(tasks);
            log.debug("批量更新会话元数据完成, 条数: {}", updates.size());
        } catch (Exception e) {
            log.error("批量更新会话元数据失败, 条数: {}", updates == null ? 0 : updates.size(), e);
        }
    }

    /**
     * 获取所有会话列表元数据（V3增强版：合并元数据+未读数）
     */
    @Override
    public Map<String, String> getAllChatListMetadata(String userId) {
        String redisKey = CHAT_LIST_KEY_PREFIX + userId;

        try {
            Map<String, String> allFields = redissonUtils.getAllHashWithStringCodec(redisKey);

            if (allFields == null || allFields.isEmpty()) {
                log.debug("用户{}无会话列表元数据", userId);
                return new HashMap<>();
            }

            // 【混合优化方案】meta字段可逆，unread字段用hash匹配
            Map<String, String> result = new HashMap<>();
            Map<String, String> hashToUnreadMap = new HashMap<>();  // hash -> unread

            // 第一遍：收集数据
            for (Map.Entry<String, String> entry : allFields.entrySet()) {
                String field = entry.getKey();
                String value = entry.getValue();

                if (field.endsWith(META_SUFFIX)) {
                    // 优化格式：可逆压缩 -> 反解出chatId
                    String originalChatId = ChatFieldOptimizer.extractChatIdFromField(field, META_SUFFIX);
                    if (originalChatId != null) {
                        try {
                            String decompressed = CompressionUtil.decompressFromBase64(value);
                            result.put(originalChatId, decompressed);
                        } catch (Exception e) {
                            log.error("解压会话元数据失败, userId: {}, chatId: {}", userId, originalChatId, e);
                        }
                    }
                } else if (field.endsWith(UNREAD_SUFFIX)) {
                    // 优化格式：纯hash -> 提取hash用于匹配
                    String hashValue = ChatFieldOptimizer.extractHashFromField(field, UNREAD_SUFFIX);
                    if (hashValue != null) {
                        hashToUnreadMap.put(hashValue, value);
                    }
                } else if (field.endsWith(CLEAR_TS_SUFFIX)) {
                    // 忽略 clear_ts 字段
                }
            }

            // 第二遍：合并未读数到元数据 JSON 中
            for (Map.Entry<String, String> entry : result.entrySet()) {
                String originalChatId = entry.getKey();
                String metaJson = entry.getValue();

                try {
                    JSONObject metadata = JSONUtil.parseObj(metaJson);

                    // 通过 chatId 计算 hash，然后查找对应的未读数
                    String hashValue = ChatFieldOptimizer.hashChatId(originalChatId);
                    String unread = hashToUnreadMap.getOrDefault(hashValue, "0");
                    metadata.set("u", Long.parseLong(unread));

                    result.put(originalChatId, metadata.toString());
                } catch (Exception e) {
                    log.error("合并未读数失败, userId: {}, chatId: {}", userId, originalChatId, e);
                }
            }

            log.debug("查询会话列表元数据, userId: {}, 会话数: {}", userId, result.size());
            return result;

        } catch (Exception e) {
            log.error("查询会话列表元数据失败, userId: {}", userId, e);
            return new HashMap<>();
        }
    }
    
    /**
     * 获取单个会话的元数据（V3增强版：合并元数据+未读数）
     */
    @Override
    public String getChatMetadata(String userId, String chatId) {
        String redisKey = CHAT_LIST_KEY_PREFIX + userId;
        
        try {
            // 获取元数据（使用优化的field名称）
            String metaField = ChatFieldOptimizer.buildOptimizedField(chatId, META_SUFFIX);
            String compressed = redissonUtils.getHashWithStringCodec(redisKey, metaField);
            if (compressed == null) {
                return null;
            }
            
            String metaJson = CompressionUtil.decompressFromBase64(compressed);
            
            // 获取未读数（使用优化的field名称）
            String unreadField = ChatFieldOptimizer.buildOptimizedField(chatId, UNREAD_SUFFIX);
            String unreadStr = redissonUtils.getHashWithStringCodec(redisKey, unreadField);
            long unread = unreadStr != null ? Long.parseLong(unreadStr) : 0;
            
            // 合并
            JSONObject metadata = JSONUtil.parseObj(metaJson);
            metadata.set("u", unread);
            
            return metadata.toString();
        } catch (Exception e) {
            log.error("查询会话元数据失败, userId: {}, chatId: {}", userId, chatId, e);
            return null;
        }
    }
    
    /**
     * 清零未读数（V3增强版：原子操作 + 记录时间戳）
     */
    @Override
    public void clearUnreadCount(String userId, String chatId) {
        String redisKey = CHAT_LIST_KEY_PREFIX + userId;
        
        try {
            // 使用StringCodec避免序列化问题
            RMap<String, String> map = redissonClient.getMap(redisKey, StringCodec.INSTANCE);
            
            // 1. 清零未读数（使用优化的field名称）
            String unreadField = ChatFieldOptimizer.buildOptimizedField(chatId, UNREAD_SUFFIX);
            map.put(unreadField, "0");
            
            // 2. 【关键】记录清零时间戳，防止旧消息递增（使用优化的field名称）
            long clearTimestamp = System.currentTimeMillis();
            String clearTsField = ChatFieldOptimizer.buildOptimizedField(chatId, CLEAR_TS_SUFFIX);
            map.put(clearTsField, String.valueOf(clearTimestamp));
            
            log.debug("清零会话未读数（记录时间戳）, userId: {}, chatId: {}, clearTs: {}", 
                userId, chatId, clearTimestamp);
            
        } catch (Exception e) {
            log.error("清零会话未读数失败, userId: {}, chatId: {}", userId, chatId, e);
        }
    }
    
    /**
     * 删除会话元数据（V3增强版：删除所有相关字段）
     */
    @Override
    public void deleteChatMetadata(String userId, String chatId) {
        String redisKey = CHAT_LIST_KEY_PREFIX + userId;
        
        try {
            // 删除元数据、未读数、清零时间戳、摘要时间戳、未读去重游标五个字段（使用优化的field名称）
            String metaField = ChatFieldOptimizer.buildOptimizedField(chatId, META_SUFFIX);
            String unreadField = ChatFieldOptimizer.buildOptimizedField(chatId, UNREAD_SUFFIX);
            String clearTsField = ChatFieldOptimizer.buildOptimizedField(chatId, CLEAR_TS_SUFFIX);
            String metaTsField = ChatFieldOptimizer.buildOptimizedField(chatId, META_TS_SUFFIX);
            String lastMsgField = ChatFieldOptimizer.buildOptimizedField(chatId, LAST_MSG_SUFFIX);

            redissonUtils.deleteHashWithStringCodec(redisKey, metaField);
            redissonUtils.deleteHashWithStringCodec(redisKey, unreadField);
            redissonUtils.deleteHashWithStringCodec(redisKey, clearTsField);
            redissonUtils.deleteHashWithStringCodec(redisKey, metaTsField);
            redissonUtils.deleteHashWithStringCodec(redisKey, lastMsgField);

            log.debug("删除会话元数据, userId: {}, chatId: {}", userId, chatId);
        } catch (Exception e) {
            log.error("删除会话元数据失败, userId: {}, chatId: {}", userId, chatId, e);
        }
    }
    
    /**
     * 删除所有会话列表数据
     */
    @Override
    public void deleteAllChatList(String userId) {
        String redisKey = CHAT_LIST_KEY_PREFIX + userId;
        
        try {
            redissonUtils.delete(redisKey);
            log.debug("删除所有会话列表数据, userId: {}", userId);
        } catch (Exception e) {
            log.error("删除所有会话列表数据失败, userId: {}", userId, e);
        }
    }
}
