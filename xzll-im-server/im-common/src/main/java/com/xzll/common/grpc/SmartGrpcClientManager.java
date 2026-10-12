package com.xzll.common.grpc;

import com.xzll.common.utils.RedissonUtils;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.util.NettyAttrUtil;
import com.xzll.common.config.GrpcClientConfig;
import io.grpc.ManagedChannel;
import io.grpc.ManagedChannelBuilder;
import lombok.extern.slf4j.Slf4j;

import jakarta.annotation.PostConstruct;
import jakarta.annotation.PreDestroy;
import jakarta.annotation.Resource;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * @Author: hzz
 * @Date: 2024/12/19
 * @Description: 智能gRPC客户端管理器 - 连接复用、自动重连、负载均衡
 */
@Slf4j
public class SmartGrpcClientManager {
    
    private RedissonUtils redissonUtils;
    private GrpcClientConfig grpcClientConfig;
    
    /**
     * 默认构造函数（用于 Spring @Resource 注入场景，不推荐）
     */
    public SmartGrpcClientManager() {
    }
    
    /**
     * 推荐的构造函数 - 通过构造函数注入依赖，确保依赖不为 null
     */
    public SmartGrpcClientManager(RedissonUtils redissonUtils, GrpcClientConfig grpcClientConfig) {
        this.redissonUtils = redissonUtils;
        this.grpcClientConfig = grpcClientConfig;
    }
    
    // 为了兼容 @Resource 注入方式，提供 setter
    @Resource
    public void setRedissonUtils(RedissonUtils redissonUtils) {
        this.redissonUtils = redissonUtils;
    }
    
    @Resource
    public void setGrpcClientConfig(GrpcClientConfig grpcClientConfig) {
        this.grpcClientConfig = grpcClientConfig;
    }
    
    // 连接池：key = ip:port, value = 连接信息
    private final Map<String, ChannelInfo> channelPool = new ConcurrentHashMap<>();
    
    // 连接监控线程池
    private final ScheduledExecutorService healthCheckExecutor = 
        Executors.newScheduledThreadPool(2, r -> {
            Thread t = new Thread(r, "grpc-health-check");
            t.setDaemon(true);
            return t;
        });
    
    // 统计信息
    private final AtomicLong totalRequests = new AtomicLong(0);
    private final AtomicLong successRequests = new AtomicLong(0);
    private final AtomicLong failureRequests = new AtomicLong(0);

    // v36：用户→路由地址 进程内缓存。原实现每个 gRPC 推送都同步 HGET Redis（压测 15K/s 时
    // Redis 饱和单次 ~4-5ms，32 个消费线程被钉死在 getStub，消费封顶 ~7.4K/s）。
    // 路由仅在用户换节点时变化（毫秒级窗口由 TTL 兜底），与 connect 侧路由缓存同策略。
    private static final long ROUTE_CACHE_TTL_NANOS = java.util.concurrent.TimeUnit.SECONDS.toNanos(10);
    private static final int ROUTE_CACHE_MAX = 200_000;
    private final java.util.concurrent.ConcurrentHashMap<String, CacheEntry> routeCache = new java.util.concurrent.ConcurrentHashMap<>();
    private final java.util.concurrent.atomic.AtomicLong routeCacheHits = new java.util.concurrent.atomic.AtomicLong();

    private static final class CacheEntry {
        final String address;
        final long expiresAtNanos;
        CacheEntry(String address, long expiresAtNanos) {
            this.address = address;
            this.expiresAtNanos = expiresAtNanos;
        }
    }

    @PostConstruct
    public void init() {
        // 启动健康检查
        startHealthCheck();
        log.info("SmartGrpcClientManager 初始化完成, 默认端口:{}", grpcClientConfig.getDefaultPort());
    }
    
    @PreDestroy
    public void shutdown() {
        healthCheckExecutor.shutdown();
        closeAllChannels();
        log.info("SmartGrpcClientManager 已关闭");
    }
    
    /**
     * 智能获取stub - 自动路由、连接复用（v36：路由走进程内 TTL 缓存，miss 才查 Redis）
     */
    public GrpcStubWrapper getStub(String userId) {
        // 1. 获取用户所在服务器（进程内缓存优先）
        long now = System.nanoTime();
        java.util.concurrent.ConcurrentHashMap<String, CacheEntry> cache = this.routeCache;
        CacheEntry hit = cache.get(userId);
        String routeAddress;
        if (hit != null && hit.expiresAtNanos > now) {
            routeCacheHits.incrementAndGet();
            routeAddress = hit.address;
        } else {
            routeAddress = redissonUtils.getHash(
                ImConstant.RedisKeyConstant.ROUTE_PREFIX,
                userId
            );

            if (routeAddress == null) {
                // 负缓存不建：用户上线会写路由，miss 保留直查语义
                throw new RuntimeException("用户 " + userId + " 不在线或未找到路由信息");
            }
            if (cache.size() >= ROUTE_CACHE_MAX) {
                cache.clear(); // 简单防膨胀：清空重建（账号池规模远小于上限时不触发）
            }
            cache.put(userId, new CacheEntry(routeAddress, now + ROUTE_CACHE_TTL_NANOS));
        }

        String ip = NettyAttrUtil.getIpStr(routeAddress);
        int port = grpcClientConfig.getDefaultPort(); // 使用配置端口
        log.debug("为用户{} 路由到服务器: {}:{}", userId, ip, port);
        
        return getStubByIP(ip, port);
    }
    
    /**
     * 根据IP获取stub
     */
    public GrpcStubWrapper getStubByIP(String ip, int port) {
        String key = ip + ":" + port;
        
        ChannelInfo channelInfo = channelPool.compute(key, (k, existing) -> {
            if (existing != null && existing.isHealthy()) {
                existing.incrementUsage();
                return existing;
            }
            
            // 创建新连接（连接参数日志在 createChannel 内输出）
            ChannelInfo newInfo = createChannel(ip, port);
            return newInfo;
        });
        
        return new GrpcStubWrapper(channelInfo, this);
    }
    
    /**
     * 批量获取stub - 按服务器分组
     * ch08批B2(R07)：路由查询由逐用户串行 HMGET（N 次 RTT）改为一次批量 HMGET（1 次 RTT）——
     * userLogin:server:{uid} 是单一 hash、field=uid，天然支持批量。
     */
    public Map<String, GrpcStubWrapper> getStubsForUsers(List<String> userIds) {
        Map<String, List<String>> serverUserMap = new HashMap<>();
        int port = grpcClientConfig.getDefaultPort();

        // 一次批量取全部路由（ch08批B2审查(P1-1)：路由 hash 为默认编解码写入，必须用 batchGetHash（默认编解码），
        // StringCodec 读必全 miss）
        Map<String, String> routes = redissonUtils.batchGetHash(
            ImConstant.RedisKeyConstant.ROUTE_PREFIX, userIds);

        // 按服务器分组用户
        for (String userId : userIds) {
            String routeAddress = routes.get(userId);
            if (routeAddress != null) {
                String ip = NettyAttrUtil.getIpStr(routeAddress);
                String key = ip + ":" + port;
                serverUserMap.computeIfAbsent(key, k -> new CopyOnWriteArrayList<>()).add(userId);
            } else {
                log.debug("用户 {} 无路由信息（离线），跳过分组", userId);
            }
        }

        // 为每个服务器创建一个stub
        Map<String, GrpcStubWrapper> result = new HashMap<>();
        serverUserMap.forEach((serverKey, users) -> {
            String[] parts = serverKey.split(":");
            String ip = parts[0];
            int p = Integer.parseInt(parts[1]);

            GrpcStubWrapper stub = getStubByIP(ip, p);
            result.put(serverKey, stub);
        });

        return result;
    }
    
    /**
     * 创建新连接
     * ch08批A(P06)：连接参数改走 GrpcClientConfig（默认值对齐原硬编码，行为不变，不再无视配置）
     */
    private ChannelInfo createChannel(String ip, int port) {
        GrpcClientConfig cfg = grpcClientConfig != null ? grpcClientConfig : new GrpcClientConfig();
        ManagedChannel channel = ManagedChannelBuilder.forAddress(ip, port)
                .usePlaintext()
                // SEC-18 F3: channel 级客户端拦截——跨节点中继调用自动携带 x-internal-key，
                // 与对端服务端拦截器（InternalAuthServerInterceptor）共享同一配置密钥
                .intercept(GrpcInternalAuth.clientInterceptor(cfg::getInternalKey))
                .keepAliveTime(cfg.getKeepAliveTime(), TimeUnit.SECONDS)
                .keepAliveTimeout(cfg.getKeepAliveTimeout(), TimeUnit.SECONDS)
                .maxInboundMessageSize(cfg.getMaxInboundMessageSize())
                .maxInboundMetadataSize(cfg.getMaxInboundMetadataSize())
                .build();

        log.info("创建新的gRPC连接到: {}:{} (keepAlive={}/{}s, maxInbound={}KB)",
                ip, port, cfg.getKeepAliveTime(), cfg.getKeepAliveTimeout(), cfg.getMaxInboundMessageSize() / 1024);
        return new ChannelInfo(ip, port, channel);
    }
    
    /**
     * 启动健康检查
     */
    private void startHealthCheck() {
        healthCheckExecutor.scheduleAtFixedRate(() -> {
            try {
                checkChannelHealth();
            } catch (Exception e) {
                log.error("健康检查异常", e);
            }
        }, 30, 30, TimeUnit.SECONDS);
    }
    
    /**
     * 检查连接健康状态
     */
    private void checkChannelHealth() {
        channelPool.forEach((key, channelInfo) -> {
            if (channelInfo.isExpired() || !channelInfo.isHealthy()) {
                log.info("关闭不健康的连接: {}", key);
                closeChannel(key);
            }
        });
    }
    
    /**
     * 关闭指定连接
     */
    public void closeChannel(String key) {
        ChannelInfo channelInfo = channelPool.remove(key);
        if (channelInfo != null) {
            channelInfo.close();
            log.info("关闭gRPC连接: {}", key);
        }
    }
    
    /**
     * 关闭所有连接
     */
    public void closeAllChannels() {
        channelPool.forEach((key, channelInfo) -> {
            try {
                channelInfo.close();
                log.info("关闭gRPC连接: {}", key);
            } catch (Exception e) {
                log.error("关闭gRPC连接异常: {}", key, e);
            }
        });
        channelPool.clear();
    }
    
    /**
     * 获取统计信息
     */
    public Map<String, Object> getStats() {
        Map<String, Object> stats = new ConcurrentHashMap<>();
        stats.put("totalChannels", channelPool.size());
        stats.put("totalRequests", totalRequests.get());
        stats.put("successRequests", successRequests.get());
        stats.put("failureRequests", failureRequests.get());
        stats.put("successRate", 
            totalRequests.get() > 0 ? 
            (double) successRequests.get() / totalRequests.get() : 0.0);
        
        return stats;
    }
    
    /**
     * 记录请求统计
     */
    public void recordRequest(boolean success) {
        totalRequests.incrementAndGet();
        if (success) {
            successRequests.incrementAndGet();
        } else {
            failureRequests.incrementAndGet();
        }
    }
    
    /**
     * 连接信息包装类
     */
    public static class ChannelInfo {
        private final String ip;
        private final int port;
        private final ManagedChannel channel;
        private final AtomicInteger usageCount;
        private final long createTime;
        private volatile boolean healthy;
        
        public ChannelInfo(String ip, int port, ManagedChannel channel) {
            this.ip = ip;
            this.port = port;
            this.channel = channel;
            this.usageCount = new AtomicInteger(1);
            this.createTime = System.currentTimeMillis();
            this.healthy = true;
        }
        
        public void incrementUsage() {
            usageCount.incrementAndGet();
        }
        
        public boolean isHealthy() {
            return healthy && !channel.isShutdown() && !channel.isTerminated();
        }
        
        public boolean isExpired() {
            // 连接超过5分钟且使用次数为0，则过期
            return System.currentTimeMillis() - createTime > 300000 && usageCount.get() == 0;
        }
        
        public void close() {
            healthy = false;
            if (!channel.isShutdown()) {
                channel.shutdown();
                try {
                    if (!channel.awaitTermination(5, TimeUnit.SECONDS)) {
                        channel.shutdownNow();
                    }
                } catch (InterruptedException e) {
                    channel.shutdownNow();
                    Thread.currentThread().interrupt();
                }
            }
        }
        
        public ManagedChannel getChannel() { return channel; }
        public String getIp() { return ip; }
        public int getPort() { return port; }
        public int getUsageCount() { return usageCount.get(); }
    }
    
    /**
     * gRPC Stub包装类
     */
    public static class GrpcStubWrapper {
        private final ChannelInfo channelInfo;
        private final SmartGrpcClientManager manager;
        
        public GrpcStubWrapper(ChannelInfo channelInfo, SmartGrpcClientManager manager) {
            this.channelInfo = channelInfo;
            this.manager = manager;
        }
        
        public ChannelInfo getChannelInfo() {
            return channelInfo;
        }
        
        public void close() {
            // CH08 防御性修复：channel 为同 endpoint 所有调用方共享，此处销毁会拆掉他人的连接。
            // 当前无调用方；如需主动清理，应走管理器的健康检查驱逐路径（closeChannel 由其统一调用）。
            System.err.println("[SmartGrpcClientManager] GrpcStubWrapper.close() 被调用但已禁用共享 channel 销毁: "
                    + channelInfo.getIp() + ":" + channelInfo.getPort());
        }
    }
} 