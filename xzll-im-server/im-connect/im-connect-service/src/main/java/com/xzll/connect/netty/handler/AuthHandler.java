package com.xzll.connect.netty.handler;

import cn.hutool.core.lang.Assert;
import cn.hutool.extra.spring.SpringUtil;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.constant.answercode.AnswerCode;
import io.netty.channel.ChannelHandler;
import io.netty.channel.ChannelHandlerContext;
import io.netty.channel.ChannelInboundHandlerAdapter;
import io.netty.handler.codec.http.FullHttpRequest;
import io.netty.handler.codec.http.HttpHeaders;
import lombok.extern.slf4j.Slf4j;
import org.apache.commons.lang.StringUtils;
import com.xzll.common.utils.RedissonUtils;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;
import com.xzll.connect.util.TokenUtils;

import java.net.InetSocketAddress;
import java.util.Objects;
import java.util.concurrent.TimeUnit;

/**
 * 认证处理器 - Redis分布式版本
 * 优化内容：
 * 1. 所有安全数据存储在Redis中，支持分布式部署
 * 2. 增强Token验证逻辑
 * 3. 支持Token刷新机制
 * 4. 防止暴力破解（分布式）
 * 5. 添加认证失败统计（分布式）
 * 6. IP白名单支持（分布式）
 * 7. 多设备登录控制
 * 8. 修复静态初始化Bean获取问题
 * 
 * @Author: hzz
 * @Date: 2022/6/8 17:26:24
 * @Description:
 */
@Slf4j
@Component
@ChannelHandler.Sharable
public class AuthHandler extends ChannelInboundHandlerAdapter {

    // 注入RedissonUtils，避免静态初始化问题
    @Autowired
    private RedissonUtils redissonUtils;
    
    // ============= Redis Key 前缀定义 =============
    private static final String AUTH_FAILURE_KEY_PREFIX = "im:auth:failure:";
    private static final String IP_LOCKED_KEY_PREFIX = "im:auth:locked:";
    // SEC-18 F2: 原 IP_WHITELIST_KEY_PREFIX 已随白名单分支一并删除
    
    // ============= 配置参数 =============
    
    // 是否启用认证（开发阶段可以暂时关闭）
    @Value("${im.netty.auth.enabled:true}")
    private boolean authEnabled;
    
    // Token过期时间检查
    @Value("${im.netty.auth.token-expire-check:true}")
    private boolean tokenExpireCheck;
    
    // 最大认证失败次数
    @Value("${im.netty.auth.max-auth-failures:50}")
    private int maxAuthFailures;
    
    // 认证失败锁定时间（分钟）
    @Value("${im.netty.auth.lockout-duration-minutes:1}")
    private int lockoutDurationMinutes;

    // SEC-30: 可信代理列表（逗号分隔，默认含 nginx 192.168.1.101；Nacos im.connect.trusted-proxies 可覆盖）——
    // 仅来自可信代理的请求才采信 X-Forwarded-For/X-Real-IP，直连来源忽略防伪造
    @Value("${im.connect.trusted-proxies:192.168.1.101}")
    private String trustedProxiesConfig;

    @Override
    public void channelRead(ChannelHandlerContext ctx, Object msg) {
        if (!(msg instanceof FullHttpRequest)) {
            log.debug("非HTTP请求，跳过认证处理");
            ctx.fireChannelRead(msg);
            return;
        }
        
        FullHttpRequest request = (FullHttpRequest) msg;
        // SEC-30: 真实客户端 IP（可信代理来源采信 XFF/X-Real-IP，直连用 remoteAddress）——
        // 失败计数与锁定键统一用真实 IP，防反代 IP 被锁导致全体客户端不可用（DoS 放大）
        String clientIp = extractClientIp(request, ctx);

        try {
            // SEC-18 F2: 认证分支收紧（零凭据连接根因修复，CWE-286）——
            // 原 test 分支（authEnabled=false 信任 uid 头）与白名单分支（信任 uid 头）已删除，
            // 任何连接一律执行 token 认证；uid 头彻底忽略（token 优先）。
            // 不允许任何形式的零凭据连接；authEnabled=false 仅保留告警提示配置方收敛 Nacos 配置。
            if (!authEnabled) {
                log.warn("im.netty.auth.enabled=false 不再跳过认证（SEC-18 安全默认），仍执行 token 校验：{}", clientIp);
            }

            // SEC-30 F2: 锁定期不再直接拒绝——仍尝试 token 认证，持有效 token 放行并清除锁定
            //（只惩罚失败者）；认证失败走 handleAuthFailure（保持计数+关闭）。
            boolean ipLocked = isIpLocked(clientIp);
            if (ipLocked) {
                log.warn("IP处于锁定期，尝试凭有效token解锁放行：{}", clientIp);
            }

            // 执行正常认证流程
            if (performAuthentication(ctx, request, clientIp)) {
                // 认证成功，重置失败计数
                resetAuthFailures(clientIp);

                // SEC-30 F2: 有效 token 证明身份合法，清除锁定（锁定只惩罚失败者）
                if (ipLocked) {
                    redissonUtils.deleteString(IP_LOCKED_KEY_PREFIX + clientIp);
                    log.info("【SEC-30】锁定期内有效token认证成功，已清除IP锁定：{}", clientIp);
                }

                // 移除认证处理器，避免重复认证
                ctx.pipeline().remove(this);

                // 继续处理请求
                ctx.fireChannelRead(msg);
            }

        } catch (Exception e) {
            log.error("认证处理异常，IP：{}", clientIp, e);
            handleAuthFailure(ctx, clientIp, "认证处理异常");
        }
    }

    /**
     * SEC-30: 提取真实客户端 IP。
     * 信任边界：仅当直连对端（remoteAddress）∈ 可信代理列表时，才依次采信
     * X-Forwarded-For 末跳（$proxy_add_x_forwarded_for 追加语义下末跳=nginx 追加的真实客户端 IP，不可伪造）、X-Real-IP；非可信来源（直连攻击者）伪造这些头会被忽略，
     * 回退 remoteAddress——锁定/计数只可能落在攻击者真实 IP 上。
     */
    private String extractClientIp(FullHttpRequest request, ChannelHandlerContext ctx) {
        String remoteAddr = getClientIp(ctx);
        try {
            if (trustedProxies().contains(remoteAddr)) {
                String xff = request.headers().get("X-Forwarded-For");
                if (StringUtils.isNotBlank(xff)) {
                    // SEC-30: 取末跳（$proxy_add_x_forwarded_for 追加语义下末跳=nginx 追加的真实客户端 IP，不可伪造）
                    String[] hops = xff.split(",");
                    String lastHop = hops[hops.length - 1].trim();
                    if (StringUtils.isNotBlank(lastHop)) {
                        return lastHop;
                    }
                }
                String realIp = request.headers().get("X-Real-IP");
                if (StringUtils.isNotBlank(realIp)) {
                    return realIp.trim();
                }
            }
        } catch (Exception e) {
            log.warn("【SEC-30】真实客户端IP提取异常，回退 remoteAddress：{}", remoteAddr, e);
        }
        return remoteAddr;
    }

    private java.util.Set<String> trustedProxies() {
        if (trustedProxiesCache == null && trustedProxiesConfig != null) {
            java.util.Set<String> set = new java.util.HashSet<>();
            for (String p : trustedProxiesConfig.split(",")) {
                String trimmed = p.trim();
                if (!trimmed.isEmpty()) {
                    set.add(trimmed);
                }
            }
            trustedProxiesCache = set;
        }
        return trustedProxiesCache != null ? trustedProxiesCache : java.util.Collections.emptySet();
    }

    private volatile java.util.Set<String> trustedProxiesCache;

    /**
     * 执行认证逻辑
     */
    private boolean performAuthentication(ChannelHandlerContext ctx, FullHttpRequest request, String clientIp) {
        HttpHeaders headers = request.headers();
        
        // 检查必需的认证头
        if (Objects.isNull(headers) || headers.isEmpty()) {
            log.warn("请求头为空，认证失败：{}", clientIp);
            handleAuthFailure(ctx, clientIp, "请求头为空");
            return false;
        }
        
        String token = headers.get(ImConstant.TOKEN);
        if (StringUtils.isEmpty(token)) {
            log.warn("Token为空，认证失败：{}", clientIp);
            handleAuthFailure(ctx, clientIp, "Token为空");
            return false;
        }
        
        // 验证Token并获取用户ID
        String uid = validateToken(token);
        if (StringUtils.isBlank(uid)) {
            // SEC-05: 日志脱敏，原语句输出完整 token
            log.warn("Token无效，认证失败：{}, token: {}", clientIp, TokenUtils.maskToken(token));
            handleAuthFailure(ctx, clientIp, "Token无效");
            return false;
        }
        
        // 检查用户状态
        if (!isUserValid(uid)) {
            log.warn("用户状态异常，认证失败：{}, uid: {}", clientIp, uid);
            handleAuthFailure(ctx, clientIp, "用户状态异常");
            return false;
        }
        
        // 【重要】只设置Channel属性，不设置LocalChannelManager映射
        // 原因：此时还是HTTP阶段，WebSocket握手还未完成，握手可能失败
        // LocalChannelManager映射将在握手成功后统一设置，确保状态一致性
        // 多设备登录的处理也在LocalChannelManager.addUserChannel中完成
        ctx.channel().attr(ImConstant.USER_ID_KEY).setIfAbsent(uid);
        
        log.info("认证成功：IP={}, uid={}", clientIp, uid);
        return true;
    }

    /**
     * 验证Token（新版本 - 支持设备类型和MD5）
     */
    private String validateToken(String token) {
        try {
            // 验证Token格式
            if (!TokenUtils.isValidJwtFormat(token)) {
                // SEC-05: 日志脱敏
                log.warn("Token格式无效，不是有效的JWT格式：{}", TokenUtils.maskToken(token));
                return null;
            }

            // 解析Token获取用户信息
            TokenUtils.TokenInfo tokenInfo = TokenUtils.parseTokenInfo(token);

            if (tokenInfo == null) {
                // SEC-05: 日志脱敏
                log.warn("无法解析Token信息：{}", TokenUtils.maskToken(token));
                return null;
            }
            
            // 构建Redis Key：USER_TOKEN_KEY + userId + ":" + deviceType + ":" + tokenMd5
            String redisKey = tokenInfo.buildRedisKey(ImConstant.RedisKeyConstant.USER_TOKEN_KEY);
            
            // 从Redis获取存储的用户ID
            String storedUid = redissonUtils.getString(redisKey);
            
            if (StringUtils.isNotBlank(storedUid)) {
                // 验证存储的用户ID与Token中解析的用户ID是否一致
                if (!storedUid.equals(tokenInfo.getUserId())) {
                    log.warn("Token中的用户ID与Redis存储的不一致：token_uid={}, stored_uid={}", 
                        tokenInfo.getUserId(), storedUid);
                    return null;
                }
                
                // 如果启用了Token过期检查，验证Redis key的过期时间
                if (tokenExpireCheck) {
                    Long expireTime = redissonUtils.getExpire(redisKey, TimeUnit.MILLISECONDS);
                    if (expireTime != null && expireTime < 0) {
                        log.warn("Token已过期：redisKey={}, tokenInfo={}", redisKey, tokenInfo);
                        return null;
                    }
                }
                
                log.debug("Token验证成功：userId={}, deviceType={}, redisKey={}", 
                    tokenInfo.getUserId(), tokenInfo.getDeviceType().getDescription(), redisKey);
                
                return tokenInfo.getUserId();
            } else {
                log.warn("Redis中未找到Token记录：redisKey={}, tokenInfo={}", redisKey, tokenInfo);
            }
            
        } catch (Exception e) {
            // SEC-05: 日志脱敏
            log.error("Token验证异常：token={}", TokenUtils.maskToken(token), e);
        }
        
        return null;
    }

    /**
     * 检查用户是否有效
     */
    private boolean isUserValid(String uid) {
        try {
            // 检查用户是否在黑名单中（可选功能，暂时注释）
            // String blacklistKey = "userLogin:blacklist:" + uid;
            // String blacklistValue = redissonUtils.getString(blacklistKey);
            // if (StringUtils.isNotBlank(blacklistValue)) {
            //     log.warn("用户在黑名单中：{}", uid);
            //     return false;
            // }
            
            return true;
        } catch (Exception e) {
            log.error("检查用户状态异常：{}", uid, e);
            return false;
        }
    }

    // ============= SEC-18 F2: 原 handleTestMode/handleWhitelistAccess 已删除 =============
    // 两分支原语义（authEnabled=false 或 IP 白名单命中即信任 uid 头）是零凭据连接根因
    // （round 5 P-02/P-03 帧级坐实），统一并入上方 token 认证路径。

    // ============= Redis 分布式安全功能 =============

    /**
     * 处理认证失败（原子操作版本）
     */
    private void handleAuthFailure(ChannelHandlerContext ctx, String clientIp, String reason) {
        try {
            // 原子增加失败计数
            String failureKey = AUTH_FAILURE_KEY_PREFIX + clientIp;
            org.redisson.api.RAtomicLong failureCounter = redissonUtils.getAtomicLong(failureKey);
            long currentFailures = failureCounter.incrementAndGet();
            failureCounter.expire(lockoutDurationMinutes * 2, TimeUnit.MINUTES);

            log.warn("认证失败：IP={}, 原因={}, 失败次数={}", clientIp, reason, currentFailures);

            // 检查是否需要锁定IP
            if (currentFailures >= maxAuthFailures) {
                lockIp(clientIp);
                log.warn("IP认证失败次数过多，已锁定：{}, 锁定时长：{}分钟", clientIp, lockoutDurationMinutes);
            }

        } catch (Exception e) {
            log.error("处理认证失败异常：{}", clientIp, e);
        }
        
        // 关闭连接
        ctx.channel().close();
    }

    /**
     * 检查IP是否被锁定（Redis版本）
     */
    private boolean isIpLocked(String ip) {
        try {
            String lockKey = IP_LOCKED_KEY_PREFIX + ip;
            String lockValue = redissonUtils.getString(lockKey);
            return StringUtils.isNotBlank(lockValue);
        } catch (Exception e) {
            log.error("检查IP锁定状态异常：{}", ip, e);
            return false; // 异常时不锁定，避免误伤
        }
    }

    /**
     * 锁定IP（Redis版本）
     */
    private void lockIp(String ip) {
        try {
            String lockKey = IP_LOCKED_KEY_PREFIX + ip;
            String lockValue = String.valueOf(System.currentTimeMillis());
            
            // 设置锁定标记，过期时间为配置的锁定时长
            redissonUtils.setString(lockKey, lockValue, lockoutDurationMinutes, TimeUnit.MINUTES);
            
            log.info("IP已锁定：{}, 锁定时长：{}分钟", ip, lockoutDurationMinutes);
        } catch (Exception e) {
            log.error("锁定IP异常：{}", ip, e);
        }
    }

    // SEC-18 F2: 原 isIpWhitelisted/IP_WHITELIST_KEY_PREFIX 已删除（白名单跳过认证语义随分支一并移除），
    // Redis 既有 im:auth:whitelist:* 键不再被读取，部署环境可自行清理。

    /**
     * 重置认证失败计数（Redis版本）
     */
    private void resetAuthFailures(String ip) {
        try {
            String failureKey = AUTH_FAILURE_KEY_PREFIX + ip;
            redissonUtils.deleteString(failureKey);
        } catch (Exception e) {
            log.error("重置认证失败计数异常：{}", ip, e);
        }
    }

    /**
     * 获取客户端IP
     */
    private String getClientIp(ChannelHandlerContext ctx) {
        try {
            InetSocketAddress socketAddress = (InetSocketAddress) ctx.channel().remoteAddress();
            return socketAddress.getAddress().getHostAddress();
        } catch (Exception e) {
            return "unknown";
        }
    }

    @Override
    public void exceptionCaught(ChannelHandlerContext ctx, Throwable cause) {
        String clientIp = getClientIp(ctx);
        log.error("认证处理器异常：{}", clientIp, cause);
        ctx.channel().close();
    }

    // ============= 静态方法需要懒加载获取RedissonUtils =============

    /**
     * 懒加载获取RedissonUtils Bean
     */
    private static RedissonUtils getRedissonUtils() {
        try {
            return SpringUtil.getBean(RedissonUtils.class);
        } catch (Exception e) {
            log.error("无法获取RedissonUtils Bean", e);
            return null;
        }
    }

    // ============= 分布式管理接口 =============

    // SEC-18 F2: 原 addToWhitelist/removeFromWhitelist 已删除——白名单跳过认证语义随分支一并移除，
    // 且二者本为零调用方死代码（round 3 回验）；IP 锁定防护（unlockIp/getAuthFailureCount）保留。

    /**
     * 手动解锁IP（Redis版本）
     */
    public static void unlockIp(String ip) {
        try {
            RedissonUtils redissonUtils = getRedissonUtils();
            if (redissonUtils == null) {
                log.error("无法获取RedissonUtils，解锁IP失败：{}", ip);
                return;
            }
            
            String lockKey = IP_LOCKED_KEY_PREFIX + ip;
            String failureKey = AUTH_FAILURE_KEY_PREFIX + ip;
            
            redissonUtils.deleteString(lockKey);
            redissonUtils.deleteString(failureKey);
            log.info("IP已解锁：{}", ip);
        } catch (Exception e) {
            log.error("解锁IP异常：{}", ip, e);
        }
    }

    /**
     * 获取IP的认证失败次数（Redis版本）
     */
    public static int getAuthFailureCount(String ip) {
        try {
            RedissonUtils redissonUtils = getRedissonUtils();
            if (redissonUtils == null) return 0;
            
            String failureKey = AUTH_FAILURE_KEY_PREFIX + ip;
            String failureCountStr = redissonUtils.getString(failureKey);
            return StringUtils.isNotBlank(failureCountStr) ? Integer.parseInt(failureCountStr) : 0;
        } catch (Exception e) {
            log.error("获取认证失败次数异常：{}", ip, e);
            return 0;
        }
    }

    /**
     * 获取认证统计信息（Redis版本）
     */
    public static String getAuthStats() {
        StringBuilder sb = new StringBuilder();
        sb.append("=== 分布式认证统计信息 ===\n");
        sb.append("所有安全数据存储在Redis中，支持分布式部署\n");
        sb.append("Redis Key前缀:\n");
        sb.append("  认证失败: ").append(AUTH_FAILURE_KEY_PREFIX).append("\n");
        sb.append("  IP锁定: ").append(IP_LOCKED_KEY_PREFIX).append("\n");
        
        // 注意：在分布式环境中，获取所有key的操作可能比较昂贵
        // 建议只在调试时使用，生产环境可以通过专门的监控接口查看
        
        return sb.toString();
    }
}