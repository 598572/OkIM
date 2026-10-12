package com.xzll.business.service.impl;

import com.xzll.common.utils.RedissonUtils;
import lombok.extern.slf4j.Slf4j;
import org.redisson.api.RBucket;
import org.redisson.api.RedissonClient;
import org.redisson.client.codec.StringCodec;
import org.springframework.stereotype.Service;

import jakarta.annotation.Resource;

/**
 * ch08批B1(R03)：C2C 会话已读水位（Redis 服务端持久化）。
 *
 * 背景：已读回执（READ_RECEIPT）与消息插入分别走不同 MQ 消息、并发消费无顺序保证。
 * 修复前回执只做一次 updateMulti 水位线批量，"已读先于插入"的消息永远漏标。
 * 现在：回执处理先写水位（Lua 只升不降），消息插入时读对方水位决定初始 msgStatus，
 * 插入是原子创建，闭环无竞态。
 *
 * 键：im:chat:read:wm:{chatId}:{readerUserId}，值=已读到的 msgId（雪花，数值比较），TTL 30 天。
 */
@Slf4j
@Service
public class ChatReadWatermarkService {

    private static final String WM_KEY_PREFIX = "im:chat:read:wm:";
    private static final long WM_TTL_SECONDS = 30 * 24 * 3600L;

    /** 只升不降：新水位 > 当前水位才 SET+EXPIRE（数值比较），返回 1=已推进 0=保持 */
    private static final String LUA_SET_WATERMARK =
        "local cur = tonumber(redis.call('GET', KEYS[1])); " +
        "local nv = tonumber(ARGV[1]); " +
        "if nv == nil then return 0; end; " +
        "if cur == nil or nv > cur then " +
        "  redis.call('SET', KEYS[1], ARGV[1], 'EX', tonumber(ARGV[2])); " +
        "  return 1; " +
        "end; " +
        "return 0;";

    @Resource
    private RedissonUtils redissonUtils;

    @Resource
    private RedissonClient redissonClient;

    /**
     * 记录已读水位（只升不降）。
     *
     * @return true=水位已推进；false=旧水位被忽略
     */
    public boolean recordWatermark(String chatId, String readerUserId, String lastReadMsgId) {
        if (isBlank(chatId) || isBlank(readerUserId) || isBlank(lastReadMsgId)) {
            return false;
        }
        try {
            Long r = redissonUtils.executeLuaScriptAsLongWithStringCodec(
                LUA_SET_WATERMARK,
                java.util.Collections.singletonList(wmKey(chatId, readerUserId)),
                lastReadMsgId, String.valueOf(WM_TTL_SECONDS));
            return r != null && r == 1L;
        } catch (Exception e) {
            log.error("记录已读水位失败（不影响主流程）: chatId={}, reader={}, lastReadMsgId={}",
                chatId, readerUserId, lastReadMsgId, e);
            return false;
        }
    }

    /**
     * 读取已读水位；无记录返回 0。
     * 读取失败同样返回 0（退化为修复前行为：插入落 SERVER_RECEIVED，等待回执 updateMulti 补齐）。
     */
    public long getWatermark(String chatId, String userId) {
        if (isBlank(chatId) || isBlank(userId)) {
            return 0L;
        }
        try {
            RBucket<String> bucket = redissonClient.getBucket(wmKey(chatId, userId), StringCodec.INSTANCE);
            String v = bucket.get();
            return v != null ? Long.parseLong(v) : 0L;
        } catch (Exception e) {
            log.warn("读取已读水位失败，按无水位处理: chatId={}, userId={}", chatId, userId, e);
            return 0L;
        }
    }

    private String wmKey(String chatId, String userId) {
        return WM_KEY_PREFIX + chatId + ":" + userId;
    }

    /**
     * v22c：批量读取已读水位（1 次 pipeline 往返替代 N 次 RBucket.get）。
     * 背景：saveC2CMsgBatch 原在转换循环内逐条 getWatermark——500/批 × ~0.3ms RTT ≈ 150ms/批，
     * 是"消费追不上生产"的第三大隐形开销（前两个：dup 预检 374ms、修复任务风暴）。
     *
     * @param chatUserPairs 元素为 chatId + '\u0001' + userId 的组合键
     * @return 组合键 → 水位（未命中/失败者不在 map 中，按无水位处理）
     */
    public java.util.Map<String, Long> getWatermarks(java.util.Collection<String> chatUserPairs) {
        java.util.Map<String, Long> out = new java.util.HashMap<>(Math.max(16, chatUserPairs.size() * 2));
        if (chatUserPairs == null || chatUserPairs.isEmpty()) {
            return out;
        }
        try {
            org.redisson.api.RBatch batch = redissonClient.createBatch();
            java.util.Map<String, org.redisson.api.RFuture<?>> futures =
                    new java.util.HashMap<>(chatUserPairs.size() * 2);
            for (String pair : chatUserPairs) {
                int sep = pair.indexOf('\u0001');
                if (sep <= 0) {
                    continue;
                }
                String key = wmKey(pair.substring(0, sep), pair.substring(sep + 1));
                futures.put(pair, batch.getBucket(key, StringCodec.INSTANCE).getAsync());
            }
            batch.execute();
            for (java.util.Map.Entry<String, org.redisson.api.RFuture<?>> en : futures.entrySet()) {
                try {
                    Object v = en.getValue().getNow();
                    if (v != null) {
                        out.put(en.getKey(), Long.parseLong(v.toString()));
                    }
                } catch (Exception ignored) {
                    // 单键失败按无水位处理（与单条语义一致）
                }
            }
        } catch (Exception e) {
            log.warn("批量读取已读水位失败，按无水位处理: n={}", chatUserPairs.size(), e);
        }
        return out;
    }

    private boolean isBlank(String s) {
        return s == null || s.trim().isEmpty();
    }
}
