package com.xzll.connect.service.impl;

import cn.hutool.json.JSONObject;
import cn.hutool.json.JSONUtil;
import com.xzll.common.utils.ChatFieldOptimizer;
import com.xzll.common.utils.CompressionUtil;
import com.xzll.common.utils.RedissonUtils;
import com.xzll.connect.metrics.GroupPushMetrics;
import com.xzll.connect.service.ChatListService;
import lombok.extern.slf4j.Slf4j;
import org.redisson.api.RMap;
import org.redisson.api.RedissonClient;
import org.redisson.client.codec.StringCodec;
import org.springframework.stereotype.Service;

import jakarta.annotation.Resource;
import java.util.Collections;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.TimeUnit;

/**
 * @Author: hzz
 * @Date: 2025/11/19
 * @Description: 会话列表服务实现类（Connect模块版本）
 *
 * 使用与business模块相同的优化Redis格式，确保跨模块读写兼容：
 * - meta字段: {HighPerformanceCompressed}:meta → LZ4压缩的JSON
 * - unread字段: {md5_8char}:unread → 未读数
 * - clear_ts字段: {md5_8char}:clear_ts → 清零时间戳
 */
@Slf4j
@Service
public class ChatListServiceImpl implements ChatListService {

    @Resource
    private RedissonClient redissonClient;

    @Resource
    private RedissonUtils redissonUtils;

    @org.springframework.context.annotation.Lazy
    @Resource
    private com.xzll.connect.service.ChatListAggregator chatListAggregator;

    private static final String CHAT_LIST_KEY_PREFIX = "chat:list:";
    private static final String META_SUFFIX = ":meta";
    private static final String UNREAD_SUFFIX = ":unread";
    private static final String CLEAR_TS_SUFFIX = ":clear_ts";
    // ch08批B1(R04)：摘要时间戳裸字段 + 未读去重游标（与 business 版同构）
    private static final String META_TS_SUFFIX = ":meta_ts";
    private static final String LAST_MSG_SUFFIX = ":lastmsg";
    private static final long CHAT_LIST_TTL_DAYS = 30;

    /**
     * ch08批B1(R04)/批D(P02)：与 business 版同构的单 Lua 原子脚本——
     * msgId 去重 + clear_ts 防护 + 摘要时间戳比较 + 条件递增未读，3 RTT → 1 RTT。
     * KEYS[1]=chat:list:{userId}
     * ARGV: [1]clearTsField [2]metaTsField [3]metaField [4]metaValue [5]unreadField
     *       [6]lastMsgField [7]msgId [8]timestamp [9]incrFlag
     */
    private static final String LUA_UPDATE_CHAT_META =
        "local ts = tonumber(ARGV[8]); " +
        "local lastMsg = redis.call('HGET', KEYS[1], ARGV[6]); " +
        "if lastMsg == ARGV[7] then return {'0','-1'}; end; " +
        "local skipUnread = 0; " +
        "if ARGV[9] == '1' then " +
        "  local clearTs = redis.call('HGET', KEYS[1], ARGV[1]); " +
        "  if clearTs and ts <= tonumber(clearTs) then skipUnread = 1; end; " +
        "end; " +
        "local metaTs = redis.call('HGET', KEYS[1], ARGV[2]); " +
        "if (not metaTs) or ts > tonumber(metaTs) then " +
        "  redis.call('HSET', KEYS[1], ARGV[2], tostring(ts)); " +
        "  redis.call('HSET', KEYS[1], ARGV[3], ARGV[4]); " +
        "  redis.call('HSET', KEYS[1], ARGV[6], ARGV[7]); " +
        "end; " +
        "local newUnread = -1; " +
        "if skipUnread == 0 then " +
        "  local current = redis.call('HGET', KEYS[1], ARGV[5]); " +
        "  newUnread = (current and tonumber(current) or 0) + 1; " +
        "  redis.call('HSET', KEYS[1], ARGV[5], tostring(newUnread)); " +
        "end; " +
        "return {tostring(1), tostring(newUnread)};";

    // ch08 批 F（群聊 P0）：单 EVAL 多成员批量版——语义与单成员脚本一致
    // （msgId 去重 / clear_ts 防护 / meta_ts 比较 / 未读+1 / TTL<29d 才续期），
    // KEYS[i]=chat:list:{uid_i}，ARGV 与单成员版相同（不含 incrFlag，恒为递增）。
    private static final String LUA_GROUP_BATCH_UPDATE =
        "local updated = 0; " +
        "local ttlMin = 2592000 - 86400; " +
        "for i = 1, #KEYS do " +
        "  local key = KEYS[i]; " +
        "  local lastMsg = redis.call('HGET', key, ARGV[6]); " +
        "  if lastMsg ~= ARGV[7] then " +
        "    local skipUnread = 0; " +
        "    local clearTs = redis.call('HGET', key, ARGV[1]); " +
        "    if clearTs and tonumber(ARGV[8]) <= tonumber(clearTs) then skipUnread = 1; end; " +
        "    local metaTs = redis.call('HGET', key, ARGV[2]); " +
        "    if (not metaTs) or tonumber(ARGV[8]) > tonumber(metaTs) then " +
        "      redis.call('HSET', key, ARGV[2], ARGV[8]); " +
        "      redis.call('HSET', key, ARGV[3], ARGV[4]); " +
        "      redis.call('HSET', key, ARGV[6], ARGV[7]); " +
        "    end; " +
        "    if skipUnread == 0 then " +
        "      local current = redis.call('HGET', key, ARGV[5]); " +
        "      local newUnread = (current and tonumber(current) or 0) + 1; " +
        "      redis.call('HSET', key, ARGV[5], tostring(newUnread)); " +
        "    end; " +
        "    if redis.call('TTL', key) < ttlMin then " +
        "      redis.call('EXPIRE', key, 2592000); " +
        "    end; " +
        "    updated = updated + 1; " +
        "  end; " +
        "end; " +
        "return updated;";

    @Override
    public int updateChatListMetadataBatch(String chatId, String msgId, String fromUserId, long timestamp,
                                           java.util.List<String> userIds) {
        // ch08 批 F（群聊 P0，v2 修正版）：同一条群消息对 N 个接收方的元数据完全相同 →
        // 压缩一次；RBatch 管道一次网络往返提交 N 个（EVALSHA + EXPIRE）。
        // 教训：单 EVAL 多成员 Lua 每成员 ~10 次 redis.call 的解释器开销（~20-50µs/次）
        // 导致 Redis 单线程被占 100-400ms/消息（比管道版慢 100 倍）——见慢广播分段计时。
        // 管道内直接命令每条 ~1-2µs，500 成员 ≈ 3-5ms 服务端耗时。
        if (chatId == null || msgId == null || userIds == null || userIds.isEmpty()) {
            return 0;
        }
        try {
            JSONObject metadata = new JSONObject();
            metadata.set("m", msgId);
            metadata.set("t", timestamp);
            metadata.set("f", fromUserId);
            metadata.set("c", chatId);
            String compressedValue = CompressionUtil.compressToBase64(metadata.toString());

            org.redisson.api.RBatch batch = redissonClient.createBatch();
            int n = 0;
            for (String userId : userIds) {
                if (userId == null || userId.isEmpty()) {
                    continue;
                }
                String redisKey = CHAT_LIST_KEY_PREFIX + userId;
                batch.getScript(StringCodec.INSTANCE).evalAsync(
                    org.redisson.api.RScript.Mode.READ_WRITE,
                    LUA_UPDATE_CHAT_META,
                    org.redisson.api.RScript.ReturnType.MULTI,
                    java.util.Collections.singletonList(redisKey),
                    ChatFieldOptimizer.buildOptimizedField(chatId, CLEAR_TS_SUFFIX),
                    ChatFieldOptimizer.buildOptimizedField(chatId, META_TS_SUFFIX),
                    ChatFieldOptimizer.buildOptimizedField(chatId, META_SUFFIX),
                    compressedValue,
                    ChatFieldOptimizer.buildOptimizedField(chatId, UNREAD_SUFFIX),
                    ChatFieldOptimizer.buildOptimizedField(chatId, LAST_MSG_SUFFIX),
                    msgId,
                    String.valueOf(timestamp),
                    "1");
                batch.getMap(redisKey, StringCodec.INSTANCE).expireAsync(CHAT_LIST_TTL_DAYS, TimeUnit.DAYS);
                n++;
            }
            batch.execute();
            GroupPushMetrics.groupChatlistBatchMembers.inc(n);
            GroupPushMetrics.groupChatlistBatchRuns.inc();
            return n;
        } catch (Exception e) {
            log.error("[批量更新会话列表] 失败 - chatId:{}, msgId:{}, members:{}, err:{}",
                chatId, msgId, userIds == null ? 0 : userIds.size(), e.getMessage());
            return 0;
        }
    }

    @Override
    public void updateChatListMetadata(String userId, String chatId, String msgId, String fromUserId, long timestamp) {
        if (userId == null || chatId == null || msgId == null) {
            log.warn("[更新会话列表] 参数为空 - userId:{}, chatId:{}, msgId:{}", userId, chatId, msgId);
            return;
        }

        String redisKey = CHAT_LIST_KEY_PREFIX + userId;

        try {
            // 构建元数据JSON并压缩
            JSONObject metadata = new JSONObject();
            metadata.set("m", msgId);
            metadata.set("t", timestamp);
            metadata.set("f", fromUserId);
            metadata.set("c", chatId);
            String compressedValue = CompressionUtil.compressToBase64(metadata.toString());

            // 单 Lua 原子完成去重/防护/覆盖比较/未读递增
            java.util.List<String> args = java.util.Arrays.asList(
                ChatFieldOptimizer.buildOptimizedField(chatId, CLEAR_TS_SUFFIX),
                ChatFieldOptimizer.buildOptimizedField(chatId, META_TS_SUFFIX),
                ChatFieldOptimizer.buildOptimizedField(chatId, META_SUFFIX),
                compressedValue,
                ChatFieldOptimizer.buildOptimizedField(chatId, UNREAD_SUFFIX),
                ChatFieldOptimizer.buildOptimizedField(chatId, LAST_MSG_SUFFIX),
                msgId,
                String.valueOf(timestamp),
                "1");
            redissonUtils.executeLuaScriptAsStringListUseStringCodec(
                LUA_UPDATE_CHAT_META, java.util.Collections.singletonList(redisKey), args.toArray());

            // 设置过期时间
            redissonClient.getMap(redisKey, StringCodec.INSTANCE).expire(CHAT_LIST_TTL_DAYS, TimeUnit.DAYS);

            log.debug("[更新会话列表] 成功（Lua 原子版） - userId:{}, chatId:{}, msgId:{}", userId, chatId, msgId);

        } catch (Exception e) {
            log.error("[更新会话列表] 失败 - userId:{}, chatId:{}, msgId:{}", userId, chatId, msgId, e);
        }
    }

    @Override
    public Map<String, String> getAllChatListMetadata(String userId) {
        if (userId == null) {
            return Collections.emptyMap();
        }

        String redisKey = CHAT_LIST_KEY_PREFIX + userId;

        try {
            Map<String, String> allFields = redissonUtils.getAllHashWithStringCodec(redisKey);

            if (allFields == null || allFields.isEmpty()) {
                log.debug("[获取会话列表] 无数据 - userId:{}", userId);
                return new HashMap<>();
            }

            Map<String, String> result = new HashMap<>();
            Map<String, String> hashToUnreadMap = new HashMap<>();

            // 第一遍：收集数据
            for (Map.Entry<String, String> entry : allFields.entrySet()) {
                String field = entry.getKey();
                String value = entry.getValue();

                if (field.endsWith(META_SUFFIX)) {
                    String originalChatId = ChatFieldOptimizer.extractChatIdFromField(field, META_SUFFIX);
                    if (originalChatId != null) {
                        try {
                            String decompressed = CompressionUtil.decompressFromBase64(value);
                            result.put(originalChatId, decompressed);
                        } catch (Exception e) {
                            log.error("[获取会话列表] 解压失败 - userId:{}, chatId:{}", userId, originalChatId, e);
                        }
                    }
                } else if (field.endsWith(UNREAD_SUFFIX)) {
                    String hashValue = ChatFieldOptimizer.extractHashFromField(field, UNREAD_SUFFIX);
                    if (hashValue != null) {
                        hashToUnreadMap.put(hashValue, value);
                    }
                }
            }

            // 第二遍：合并未读数
            for (Map.Entry<String, String> entry : result.entrySet()) {
                String originalChatId = entry.getKey();
                String hashValue = ChatFieldOptimizer.hashChatId(originalChatId);
                String unread = hashToUnreadMap.getOrDefault(hashValue, "0");

                try {
                    JSONObject metadata = JSONUtil.parseObj(entry.getValue());
                    metadata.set("u", Long.parseLong(unread));
                    result.put(originalChatId, metadata.toString());
                } catch (Exception e) {
                    log.error("[获取会话列表] 合并未读数失败 - userId:{}, chatId:{}", userId, originalChatId, e);
                }
            }

            log.debug("[获取会话列表] 成功 - userId:{}, count:{}", userId, result.size());
            return result;

        } catch (Exception e) {
            log.error("[获取会话列表] 失败 - userId:{}", userId, e);
            return new HashMap<>();
        }
    }

    @Override
    public String getChatMetadata(String userId, String chatId) {
        if (userId == null || chatId == null) {
            return null;
        }

        String redisKey = CHAT_LIST_KEY_PREFIX + userId;

        try {
            String metaField = ChatFieldOptimizer.buildOptimizedField(chatId, META_SUFFIX);
            String compressed = redissonUtils.getHashWithStringCodec(redisKey, metaField);
            if (compressed == null) {
                return null;
            }

            String metaJson = CompressionUtil.decompressFromBase64(compressed);

            String unreadField = ChatFieldOptimizer.buildOptimizedField(chatId, UNREAD_SUFFIX);
            String unreadStr = redissonUtils.getHashWithStringCodec(redisKey, unreadField);
            long unread = unreadStr != null ? Long.parseLong(unreadStr) : 0;

            JSONObject metadata = JSONUtil.parseObj(metaJson);
            metadata.set("u", unread);

            return metadata.toString();
        } catch (Exception e) {
            log.error("[获取会话元数据] 失败 - userId:{}, chatId:{}", userId, chatId, e);
            return null;
        }
    }

    @Override
    public void clearUnreadCount(String userId, String chatId) {
        try { chatListAggregator.markCleared(userId, chatId, System.currentTimeMillis()); } catch (Exception ignore) { }
        if (userId == null || chatId == null) {
            return;
        }

        String redisKey = CHAT_LIST_KEY_PREFIX + userId;

        try {
            RMap<String, String> map = redissonClient.getMap(redisKey, StringCodec.INSTANCE);

            String unreadField = ChatFieldOptimizer.buildOptimizedField(chatId, UNREAD_SUFFIX);
            map.put(unreadField, "0");

            long clearTimestamp = System.currentTimeMillis();
            String clearTsField = ChatFieldOptimizer.buildOptimizedField(chatId, CLEAR_TS_SUFFIX);
            map.put(clearTsField, String.valueOf(clearTimestamp));

            log.debug("[清零未读数] 成功 - userId:{}, chatId:{}, clearTs:{}", userId, chatId, clearTimestamp);
        } catch (Exception e) {
            log.error("[清零未读数] 失败 - userId:{}, chatId:{}", userId, chatId, e);
        }
    }

    @Override
    public void deleteChatMetadata(String userId, String chatId) {
        if (userId == null || chatId == null) {
            return;
        }

        String redisKey = CHAT_LIST_KEY_PREFIX + userId;

        try {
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

            log.debug("[删除会话元数据] 成功 - userId:{}, chatId:{}", userId, chatId);
        } catch (Exception e) {
            log.error("[删除会话元数据] 失败 - userId:{}, chatId:{}", userId, chatId, e);
        }
    }

    @Override
    public void deleteAllChatList(String userId) {
        if (userId == null) {
            return;
        }

        String redisKey = CHAT_LIST_KEY_PREFIX + userId;

        try {
            redissonUtils.delete(redisKey);
            log.debug("[删除所有会话列表] 成功 - userId:{}", userId);
        } catch (Exception e) {
            log.error("[删除所有会话列表] 失败 - userId:{}", userId, e);
        }
    }
}
