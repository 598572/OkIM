package com.xzll.auth.service;

import com.xzll.common.constant.ImConstant;
import org.redisson.api.RBatch;
import org.redisson.api.RedissonClient;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;

import java.util.ArrayList;
import java.util.Collection;
import java.util.List;

/**
 * token 键存取助手（ch08压力优化）。
 * <p>
 * 背景：token 键形如 {@code userLogin:token:{userId}:{deviceType}:{tokenMd5}}，此前"找某用户的旧 token"
 * 一律对全键空间做模式扫描（Redisson 默认每批 10 键）。压测期 Redis 达 6 万+键时，单次登录要 6 千余次
 * SCAN 往返，实测登录耗时 1.6s+，其中 ~1.3s 卡在这里；token 校验接口同样中招。
 * <p>
 * 方案：每用户维护一个索引 SET（成员=该用户全部 token 键），增删查均为 O(k)，k=该用户 token 数（≤端数）。
 * 索引缺失时直接返回空（不扫描键空间——15 万组合轮实测：新号首次登录的全库 SCAN 打满 Redis 单核致登录雪崩，
 * 详见 listTokenKeys 注释）；token 校验则直接按 userId+deviceType+md5 构造精确键，无需任何扫描。
 */
@Component
public class TokenStoreHelper {

    private static final Logger log = LoggerFactory.getLogger(TokenStoreHelper.class);

    /** 用户 token 索引键前缀：成员 = 该用户全部 token 键（各端）。 */
    public static final String TOKEN_INDEX_PREFIX = "userLogin:token:index:";

    private final RedissonClient redissonClient;

    public TokenStoreHelper(RedissonClient redissonClient) {
        this.redissonClient = redissonClient;
    }

    /**
     * 纯函数：构造 token 键（登录写入与校验读取共用，保证两侧一致）。
     */
    public static String buildTokenKey(String userId, Integer deviceTypeCode, String tokenMd5) {
        return ImConstant.RedisKeyConstant.USER_TOKEN_KEY + userId + ":" + deviceTypeCode + ":" + tokenMd5;
    }

    /**
     * 纯函数：从 token 键中解析设备类型码；非该用户的键或无法解析的键返回 null。
     * 键形如 userLogin:token:{userId}:{deviceType}:{md5}。
     */
    public static Integer parseDeviceTypeCode(String tokenKey, String userId) {
        String prefix = ImConstant.RedisKeyConstant.USER_TOKEN_KEY + userId + ":";
        if (tokenKey == null || !tokenKey.startsWith(prefix)) {
            return null;
        }
        String rest = tokenKey.substring(prefix.length());
        int sep = rest.indexOf(':');
        if (sep <= 0) {
            return null;
        }
        try {
            return Integer.valueOf(rest.substring(0, sep));
        } catch (NumberFormatException e) {
            return null;
        }
    }

    /**
     * 列出用户全部 token 键；deviceTypeCode 非 null 时仅返回该端的键。
     * <p>
     * ch08（2026-09-18）：索引缺失时<b>不再退化扫描</b>、直接返回空。
     * 原因：15 万连接组合轮实测——5 万新注册账号各自首次登录均触发一次全键空间 SCAN
     * （28.5 万键，每次 10~24ms），250/s 登录速率下 Redis 单核被 SCAN 打满（CPU 101%），
     * 所有登录的 tryLock/SET 排队超时，登录雪崩（auth 报"系统繁忙/保存Token失败"，慢日志全为 SCAN）。
     * 语义取舍：正常账号索引随登录建立（rememberTokenKey）且有预热；索引丢失的老号残留旧 token
     * 由 TTL 兜底（与 token 同期过期），同端踢线在下次登录（索引已重建）恢复。
     */
    public List<String> listTokenKeys(String userId, Integer deviceTypeCode) {
        String indexKey = TOKEN_INDEX_PREFIX + userId;
        List<String> members = new ArrayList<>();
        try {
            // SMEMBERS 对小集合是 O(1) 级命令
            org.redisson.api.RSet<String> indexSet = redissonClient.getSet(indexKey);
            members.addAll(indexSet.readAll());
        } catch (Exception e) {
            log.warn("读取用户{}token索引失败，按空索引处理", userId, e);
        }

        if (members.isEmpty()) {
            log.warn("用户{}token索引缺失（新号或索引过期），跳过旧token清理（不扫描键空间）", userId);
            return members;
        }

        List<String> result = new ArrayList<>(members.size());
        for (String k : members) {
            Integer dev = parseDeviceTypeCode(k, userId);
            if (dev != null && (deviceTypeCode == null || dev.equals(deviceTypeCode))) {
                result.add(k);
            }
        }
        return result;
    }

    /**
     * 登记单个新 token 键进索引（滑动 TTL 与 token 有效期对齐）。
     */
    public void rememberTokenKey(String userId, String tokenKey, long ttlSeconds) {
        rememberTokenKeys(userId, java.util.Collections.singletonList(tokenKey), ttlSeconds);
    }

    /**
     * 登记多个 token 键进索引（回填路径用），ttlSeconds ≤0 时仅写成员不续期。
     */
    public void rememberTokenKeys(String userId, Collection<String> tokenKeys, long ttlSeconds) {
        if (tokenKeys == null || tokenKeys.isEmpty()) {
            return;
        }
        try {
            RBatch batch = redissonClient.createBatch();
            for (String k : tokenKeys) {
                batch.getSet(TOKEN_INDEX_PREFIX + userId).addAsync(k);
            }
            if (ttlSeconds > 0) {
                batch.getSet(TOKEN_INDEX_PREFIX + userId).expireAsync(java.time.Duration.ofSeconds(ttlSeconds));
            }
            batch.execute();
        } catch (Exception e) {
            // 索引写失败不影响主流程：校验走精确键，列表路径会自动退化扫描回填
            log.warn("维护用户{}token索引失败（不影响登录主流程）", userId, e);
        }
    }

    /**
     * 从索引摘除已删除的 token 键。
     */
    public void forgetTokenKeys(String userId, Collection<String> tokenKeys) {
        if (tokenKeys == null || tokenKeys.isEmpty()) {
            return;
        }
        try {
            redissonClient.getSet(TOKEN_INDEX_PREFIX + userId).removeAll(new ArrayList<>(tokenKeys));
        } catch (Exception e) {
            log.warn("摘除用户{}token索引成员失败（不影响主流程）", userId, e);
        }
    }
}
