package com.xzll.connect.service.impl;

import cn.hutool.json.JSONUtil;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.constant.MsgStatusEnum;
import com.xzll.common.constant.ProtoResponseCode;
import com.xzll.common.pojo.request.C2COffLineMsgAO;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.common.util.ProtoConverterUtil;
import com.xzll.common.utils.CompressionUtil;
import com.xzll.common.utils.RedissonUtils;
import com.xzll.connect.cluster.provider.C2CMsgProvider;
import com.xzll.common.config.GrpcClientConfig;
import com.xzll.common.grpc.SmartGrpcClientManager;
import com.xzll.common.util.NettyAttrUtil;
import com.xzll.grpc.C2CSendReq;
import com.xzll.grpc.ImProtoRequest;
import com.xzll.grpc.MessageServiceGrpc;
import com.xzll.grpc.WebBaseResponse;
import com.xzll.connect.netty.channel.LocalChannelManager;
import com.xzll.connect.service.C2CMsgRetryService;
import com.xzll.connect.service.dto.C2CMsgRetryEvent;
import com.xzll.grpc.C2CMsgPush;
import com.xzll.grpc.ImProtoResponse;
import com.xzll.grpc.MsgType;
import io.netty.buffer.ByteBuf;
import io.netty.buffer.Unpooled;
import io.netty.channel.Channel;
import io.netty.handler.codec.http.websocketx.BinaryWebSocketFrame;
import lombok.extern.slf4j.Slf4j;
import org.apache.commons.io.IOUtils;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.core.io.ClassPathResource;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;

import jakarta.annotation.PostConstruct;
import jakarta.annotation.Resource;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.time.LocalDateTime;
import java.time.format.DateTimeFormatter;
import java.util.*;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.stream.Collectors;

/**
 * C2C消息重试服务实现类
 * 使用Redis ZSet实现延迟队列，定时任务扫描到期消息
 *
 * ps: 此机制是消息可靠性重要一环！提供了服务端消息重推的机制
 *
 * @Author: hzz
 * @Date: 2025-11-14
 */
@Slf4j
@Service
public class C2CMsgRetryServiceImpl implements C2CMsgRetryService {
    
    private static final String TAG = "[C2C消息重试服务]";
    
    @Resource
    private RedissonUtils redissonUtils;
    
    @Resource
    private C2CMsgProvider c2CMsgProvider;

    // ch08 §12.21：推送回调按接收方条带执行（同接收方 FIFO，条带间并行）——
    // 替换 §12.20 的 mqcb 池直提（并行无序，实测 reorder 1.8%~9.3%）
    @org.springframework.beans.factory.annotation.Autowired
    private com.xzll.connect.cluster.mq.DeliveryStripeExecutor deliveryStripeExecutor;

    // ch08批B3(R08)：跨节点代发通道——接收方在其他节点在线时经 gRPC 转发重推，而非误判离线
    @Resource
    private SmartGrpcClientManager grpcClientManager;

    @Resource
    private GrpcClientConfig grpcClientConfig;
    
    // 基础配置
    @Value("${im-server.c2c.retry.enabled:true}")
    private boolean retryEnabled;
    
    @Value("${im-server.c2c.retry.max-retries:3}")
    private int maxRetries;
    
    @Value("${im-server.c2c.retry.delays:5,30,300}")
    private String delaysConfig;
    
    // ch08批B3审查(P2-2)：默认 5000——claim Lua 用 unpack 展开结果，Lua 栈上限约 8000，
    // 10000 会在积压峰值恰好瘫痪认领
    @Value("${im-server.c2c.retry.batch-size:5000}")
    private int batchSize; // 每次扫描最多处理的消息数量
    
    @Value("${im-server.c2c.retry.scan-interval:1000}")
    private long scanInterval; // 定时任务扫描间隔（毫秒），默认1000ms（1秒）

    // ===== v21：重试记账去 Redis 化 =====
    // Redis 版重试记账 = 每条消息 7 次内部操作（登记：EXISTS 墓碑+ZADD+HSET payload；
    // 删除：SET 墓碑+HEXISTS+ZREM+HDEL），10K msg/s 下吃掉 Redis 单实例 ~40% CPU，
    // 连带路由/会话元数据排队——"单实例 Redis 瓶颈"的第一大成分。
    // memory（默认）：登记/删除 O(1) 内存操作，0 次 Redis 交互；实例崩溃丢该轮重推，
    // 正确性由持久层兜底（消息已进 MQ→持久化→离线表/历史补拉，at-least-once 不依赖重试队列）。
    // redis：保留原实现（多节点共享重推池场景手动开启）。
    @Value("${im-server.c2c.retry.store:memory}")
    private String retryStore;

    private InMemoryRetryQueue memoryQueue;
    
    // 动态配置
    private int[] retryDelays;
    
    // ch08批D(P07)：重试处理池——原 newFixedThreadPool(20) 为无界队列（任务积压可无限增长），
    // 改有界队列 2000 + CallerRuns（调用方为扫描调度线程，回压安全，不涉 event loop）
    // v21：20→100 线程、队列 2000→5000——重推任务含阻塞 R08 转发，首推失败堆积时
    // 20 线程 × 500ms = 单节点重推容量仅 ~40/s，积压分钟级（实测 DeliveryP99 315s）。
    private final ExecutorService retryExecutor = new java.util.concurrent.ThreadPoolExecutor(
        100, 100, 60L, java.util.concurrent.TimeUnit.SECONDS,
        new java.util.concurrent.ArrayBlockingQueue<>(5000),
        r -> {
            Thread t = new Thread(r, "c2c-retry-dispatch");
            t.setDaemon(true);
            return t;
        },
        new java.util.concurrent.ThreadPoolExecutor.CallerRunsPolicy());
    
    // Lua脚本
    private static final String LUA_ADD_TO_RETRY_QUEUE = "lua/add_to_retry_queue.lua";
    private static final String LUA_ADD_TO_RETRY_QUEUE_BATCH = "lua/add_to_retry_queue_batch.lua";
    private static final String LUA_REMOVE_FROM_RETRY_QUEUE = "lua/remove_from_retry_queue.lua";
    private static final String LUA_REMOVE_FROM_RETRY_QUEUE_BATCH = "lua/remove_from_retry_queue_batch.lua";
    private static final String LUA_CLAIM_RETRY_MESSAGES = "lua/claim_retry_messages.lua";

    private String addToRetryQueueScript;
    private String addToRetryQueueBatchScript;
    private String removeFromRetryQueueScript;
    private String removeFromRetryQueueBatchScript;
    private String claimRetryMessagesScript;

    // ===== ch08 v13：dack 删除批量化（Redis 单线程是 10K msg/s 的第一堵墙）=====
    // dack 路径每条一次 remove Lua（实测 10K dack/s = 10K Lua/s）+ 入口登记 10K Lua/s +
    // 路由查询 ≈ 3-4 万 ops/s，直接把 Redis 单线程打满，反向拖死 ws-biz/投递池。
    // 批量化安全性：条目 executeTime = 登记+delays[0] 秒（nacos 2s）后才能被扫描器认领，
    // 扫描间隔 1s，而本缓冲刷写 ≤50ms——删除必然早于任何一次合法重推，不产生额外重复。
    // 铁律（批B dack 风暴教训）：删除只能延迟、绝不能丢——缓冲满时降级为同步单条删除。
    private static final long REMOVAL_FLUSH_INTERVAL_MS = 50;
    private static final int REMOVAL_BATCH_MAX = 500;
    private static final int REMOVAL_BUFFER_CAP = 65536;
    private final java.util.concurrent.ConcurrentLinkedQueue<String> removalBuffer =
            new java.util.concurrent.ConcurrentLinkedQueue<>();
    private final java.util.concurrent.atomic.AtomicInteger removalBufferSize =
            new java.util.concurrent.atomic.AtomicInteger();

    // ===== ch08 v13：登记批量化（R09 保序：推送回调在登记确认后执行）=====
    // 登记 Lua 同样 ~10K/s，与路由查询一起打满 Redis。批刷 ≤50ms；本地推送改为
    // afterRegistered 回调触发——登记必然先于推送落库，推送后 dack 的删除（本身也有
    // 50ms 批刷）不可能空删。缓冲满/批量失败一律降级同步登记后再推送，不丢登记。
    // ch08 §12.29：50→20ms——分段计时实测登记排队均值 28ms（≈flush 周期均值 25ms+Lua RTT），
    // 20ms 周期把每条投递的登记等待削 ~17ms（分布整体左移）
    private static final long ADD_FLUSH_INTERVAL_MS = 20;
    private static final int ADD_BATCH_MAX = 250;
    private static final int ADD_BUFFER_CAP = 65536;
    private final java.util.concurrent.ConcurrentLinkedQueue<PendingAdd> addBuffer =
            new java.util.concurrent.ConcurrentLinkedQueue<>();
    private final java.util.concurrent.atomic.AtomicInteger addBufferSize =
            new java.util.concurrent.atomic.AtomicInteger();

    /** 待登记条目：compressed 在调用方线程预压缩，afterRegistered 为推送回调（可 null）；
     *  stripeKey=toUserId 哈希（ch08 §12.21：推送回调按接收方条带保序） */
    private static final class PendingAdd {
        final String msgId;
        final long executeTime;
        final String compressed;
        final Runnable afterRegistered;
        final int stripeKey;

        PendingAdd(String msgId, long executeTime, String compressed, Runnable afterRegistered, int stripeKey) {
            this.msgId = msgId;
            this.executeTime = executeTime;
            this.compressed = compressed;
            this.afterRegistered = afterRegistered;
            this.stripeKey = stripeKey;
        }
    }

    private java.util.concurrent.ScheduledExecutorService batchFlusher;
    // ch08 §12.20：登记批刷独立线程（与删除批刷隔离，见 start 注释）
    private java.util.concurrent.ScheduledExecutorService addFlusher;
    
    /**
     * 初始化配置参数和Lua脚本
     */
    @PostConstruct
    public void initConfig() {
        // 解析重试延迟配置
        String[] delayStrs = delaysConfig.split(",");
        retryDelays = new int[delayStrs.length];
        for (int i = 0; i < delayStrs.length; i++) {
            retryDelays[i] = Integer.parseInt(delayStrs[i].trim());
        }

        // v21：内存重试队列（store=memory 默认）
        memoryQueue = new InMemoryRetryQueue(200_000);

        // 【重要】验证配置一致性：maxRetries应该等于retryDelays.length
        // 否则会导致数组越界或配置不生效
        if (maxRetries != retryDelays.length) {
            log.warn("{}配置不一致！maxRetries={} 但 retryDelays.length={}，自动调整 maxRetries 为 {}",
                TAG, maxRetries, retryDelays.length, retryDelays.length);
            maxRetries = retryDelays.length;
        }
        
        // 加载Lua脚本
        try {
            addToRetryQueueScript = loadLuaScript(LUA_ADD_TO_RETRY_QUEUE);
            addToRetryQueueBatchScript = loadLuaScript(LUA_ADD_TO_RETRY_QUEUE_BATCH);
            removeFromRetryQueueScript = loadLuaScript(LUA_REMOVE_FROM_RETRY_QUEUE);
            removeFromRetryQueueBatchScript = loadLuaScript(LUA_REMOVE_FROM_RETRY_QUEUE_BATCH);
            claimRetryMessagesScript = loadLuaScript(LUA_CLAIM_RETRY_MESSAGES);
            log.info("{}Lua脚本加载完成", TAG);
        } catch (Exception e) {
            log.error("{}Lua脚本加载失败", TAG, e);
            throw new RuntimeException("Lua脚本加载失败", e);
        }

        // v13：登记/删除批刷线程（单线程守护；删除 50ms 一刷，登记错开 25ms 防同拍挤兑）
        // ch08 §12.20（单机 5K 根因修复）：原单线程串行 add/remove 两类批刷，排空上限
        // 250条/50ms≈2500-4000条/s，喂不动单机 5000条/s 登记 → addBuffer 积压至 65536
        // 上限（≈13-26s，与 DeliveryP50 15.5s 实测吻合，83% 推送被排队）。改为：
        // ① 删除/登记各用独立线程互不挤兑；② add 每轮 drain-until-empty（≤16 批×250）。
        batchFlusher = java.util.concurrent.Executors.newSingleThreadScheduledExecutor(r -> {
            Thread t = new Thread(r, "c2c-retry-removal-flusher");
            t.setDaemon(true);
            return t;
        });
        batchFlusher.scheduleWithFixedDelay(this::flushRemovalBatchOnce,
                REMOVAL_FLUSH_INTERVAL_MS, REMOVAL_FLUSH_INTERVAL_MS, java.util.concurrent.TimeUnit.MILLISECONDS);
        addFlusher = java.util.concurrent.Executors.newSingleThreadScheduledExecutor(r -> {
                    Thread t = new Thread(r, "c2c-retry-add-flusher");
                    t.setDaemon(true);
                    return t;
                });
        addFlusher.scheduleWithFixedDelay(this::drainAddBatchBounded,
                REMOVAL_FLUSH_INTERVAL_MS + ADD_FLUSH_INTERVAL_MS / 2, ADD_FLUSH_INTERVAL_MS,
                java.util.concurrent.TimeUnit.MILLISECONDS);
        
        log.info("{}配置初始化完成 - 重试次数: {}, 延迟: {}s, 批量大小: {}, 扫描间隔: {}ms", 
            TAG, maxRetries, Arrays.toString(retryDelays), batchSize, scanInterval);
    }
    
    /**
     * 加载Lua脚本
     */
    private String loadLuaScript(String path) throws Exception {
        ClassPathResource resource = new ClassPathResource(path);
        InputStream in = resource.getInputStream();
        return IOUtils.toString(in, StandardCharsets.UTF_8);
    }
    
    /**
     * 添加消息到延迟队列（等待客户端（接收方）ACK）
     * 使用Lua脚本保证原子性：同时添加到ZSet和Hash
     * 在C2CMsgSendProtoStrategyImpl.exchange中调用
     */
    @Override
    public void addToRetryQueue(C2CSendMsgAO packet) {
        if (!retryEnabled) {
            log.debug("{}重试机制未启用，跳过 - clientMsgId: {}", TAG, packet.getClientMsgId());
            return;
        }
        
        try {
            // 构建重试事件
            C2CMsgRetryEvent retryEvent = buildRetryEvent(packet);
            // ch08压力：手写 JSON 替代 hutool 反射序列化
            String jsonValue = com.xzll.connect.util.FastJson.c2cRetryEvent(retryEvent);
            
            // LZ4压缩并Base64编码（减少Redis存储空间50-70%）
            String compressedValue = CompressionUtil.compressToBase64(jsonValue);
            
            // 计算执行时间戳（当前时间 + 延迟时间）
            long executeTime = System.currentTimeMillis() + retryDelays[0] * 1000;
            
            // 使用Lua脚本原子性添加（StringCodec性能更优）：
            // 1. ZSet存msgId（轻量级索引，~20字节）
            // 2. Hash存LZ4压缩后的完整数据（减少50-70%体积）
            Long result = redissonUtils.executeLuaScriptAsLongUseStringCodec(
                addToRetryQueueScript,
                Arrays.asList(
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_QUEUE,
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_INDEX,
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_DELIVERED + ":" + packet.getMsgId()
                ),
                compressedValue,              // 压缩后的数据
                String.valueOf(executeTime),  // 执行时间戳
                packet.getMsgId()             // 消息ID
            );
            
            if (result != null && result > 0) {
                int originalSize = jsonValue.length();
                int compressedSize = compressedValue.length();
                double ratio = CompressionUtil.compressionRatio(originalSize, compressedSize);
                
                log.info("{}消息已添加到延迟队列 - clientMsgId: {}, msgId: {}, 执行时间: {}ms后, 压缩率: {:.1f}% ({}B -> {}B)", 
                    TAG, packet.getClientMsgId(), packet.getMsgId(), retryDelays[0] * 1000, 
                    ratio, originalSize, compressedSize);
            } else if (result != null && result == 0) {
                log.info("{}消息已存在于延迟队列，跳过重复入队 - clientMsgId: {}, msgId: {}", 
                    TAG, packet.getClientMsgId(), packet.getMsgId());
            } else {
                log.warn("{}消息添加到延迟队列失败 - clientMsgId: {}, msgId: {}", 
                    TAG, packet.getClientMsgId(), packet.getMsgId());
            }
        } catch (Exception e) {
            log.error("{}添加消息到延迟队列异常 - clientMsgId: {}, msgId: {}", 
                TAG, packet.getClientMsgId(), packet.getMsgId(), e);
        }
    }
    
    /**
     * 从延迟队列删除消息（收到客户端ACK时）。
     * v13：改为入缓冲、50ms 批刷一次 Lua（单次最多 500 条）——dack 路径是 ws-biz 热路径，
     * 逐条同步 Lua 在 10K/s 下把 Redis 单线程打满。条目登记后 delays[0] 秒（≥2s）才可被
     * 扫描器认领，批刷延迟不产生额外重推；缓冲满时降级同步单条删除（删除绝不能丢，
     * 批B dack 风暴教训）。
     *
     * @param msgId 服务端消息ID（雪花算法）
     */
    @Override
    public void removeFromRetryQueue(String msgId) {
        if (msgId == null || msgId.isEmpty()) {
            return;
        }
        // v21 内存模式：O(1) 移除，0 次 Redis 交互
        if ("memory".equals(retryStore)) {
            memoryQueue.remove(msgId);
            return;
        }
        if (removalBufferSize.incrementAndGet() > REMOVAL_BUFFER_CAP) {
            // 缓冲满：撤回本次入队，降级同步删除（保序保丢失语义）
            removalBufferSize.decrementAndGet();
            removeFromRetryQueueSync(msgId);
            return;
        }
        removalBuffer.offer(msgId);
    }

    /**
     * v13：批刷一次缓冲（flusher 周期调用；package-private 便于单测）。返回本次删除条数。
     */
    int flushRemovalBatchOnce() {
        if (removalBuffer.isEmpty()) {
            return 0;
        }
        List<String> batch = new ArrayList<>(REMOVAL_BATCH_MAX);
        while (batch.size() < REMOVAL_BATCH_MAX) {
            String id = removalBuffer.poll();
            if (id == null) {
                break;
            }
            removalBufferSize.decrementAndGet();
            batch.add(id);
        }
        if (batch.isEmpty()) {
            return 0;
        }
        return removeFromRetryQueueBatchSync(batch);
    }

    private int removeFromRetryQueueBatchSync(List<String> msgIds) {
        try {
            Long removed = redissonUtils.executeLuaScriptAsLongUseStringCodec(
                removeFromRetryQueueBatchScript,
                Arrays.asList(
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_QUEUE,
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_INDEX,
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_DELIVERED
                ),
                msgIds.toArray()
            );
            return removed == null ? 0 : removed.intValue();
        } catch (Exception e) {
            // 批量删除失败绝不能静默丢：降级逐条同步删（原单条 Lua 自带异常日志）
            log.error("{}批量删除重试条目失败({}条)，降级逐条删除 - {}", TAG, msgIds.size(), e.getMessage());
            for (String id : msgIds) {
                removeFromRetryQueueSync(id);
            }
            return 0;
        }
    }

    private void removeFromRetryQueueSync(String msgId) {
        try {
            // 使用Lua脚本原子性删除（同时从ZSet和Hash删除）
            // 使用StringCodec性能更优
            Long result = redissonUtils.executeLuaScriptAsLongUseStringCodec(
                removeFromRetryQueueScript,
                Arrays.asList(
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_QUEUE,
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_INDEX,
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_DELIVERED + ":" + msgId
                ),
                msgId
            );

            if (result != null && result > 0) {
                log.debug("{}收到客户端ACK，从延迟队列删除消息 - msgId: {}", TAG, msgId);
            } else {
                log.debug("{}重试消息不存在（可能已过期或已处理） - msgId: {}", TAG, msgId);
            }
        } catch (Exception e) {
            log.error("{}从延迟队列删除消息异常 - msgId: {}", TAG, msgId, e);
        }
    }

    /**
     * v13：停机前排空删除/登记两个缓冲，避免已确认消息残留到扫描器重推、
     * 或已登记消息推送回调未执行。
     */
    @jakarta.annotation.PreDestroy
    public void flushRemovalBufferOnShutdown() {
        if (batchFlusher != null) {
            batchFlusher.shutdownNow();
        }
        if (addFlusher != null) {
            addFlusher.shutdownNow();
        }
        int guard = 0;
        try {
            while (!removalBuffer.isEmpty() && guard++ < 1000) {
                flushRemovalBatchOnce();
            }
            while (!addBuffer.isEmpty() && guard++ < 2000) {
                flushAddBatchOnce();
            }
        } catch (Exception e) {
            log.error("{}停机排空缓冲异常 - {}", TAG, e.getMessage());
        }
    }

    /**
     * ch08 v13：登记批量化 + 推送回调（R09 保序）。见接口注释。
     */
    @Override
    public void addToRetryQueueBatched(C2CSendMsgAO packet, Runnable afterRegistered) {
        if (!retryEnabled) {
            log.debug("{}重试机制未启用，跳过登记直接推送 - clientMsgId: {}", TAG, packet.getClientMsgId());
            if (afterRegistered != null) {
                afterRegistered.run();
            }
            return;
        }
        // v21：内存模式——登记=O(1) map 插入（无压缩/无 Lua/无缓冲），立即执行推送回调
        //（登记先于推送的 R09 保序语义天然成立）。队列满退化为仅推送不登记。
        if ("memory".equals(retryStore)) {
            if (buildAndOfferMemory(packet)) {
                if (afterRegistered != null) {
                    afterRegistered.run();
                }
                return;
            }
            log.warn("{}内存重试队列已满({})，本条仅推送不登记（dack 缺失走离线兜底） - msgId: {}",
                    TAG, memoryQueue.size(), packet.getMsgId());
            if (afterRegistered != null) {
                afterRegistered.run();
            }
            return;
        }
        PendingAdd pending = buildPendingAdd(packet, afterRegistered);
        if (pending == null) {
            // 预处理失败：按无登记处理（不阻断推送，SDK 重发幂等兜底）
            if (afterRegistered != null) {
                afterRegistered.run();
            }
            return;
        }
        if (addBufferSize.incrementAndGet() > ADD_BUFFER_CAP) {
            // 缓冲满：撤回入队，同步登记后立即推送（R09 保序不变，登记绝不能丢）
            addBufferSize.decrementAndGet();
            syncAddCore(pending);
            if (afterRegistered != null) {
                afterRegistered.run();
            }
            return;
        }
        addBuffer.offer(pending);
    }

    private PendingAdd buildPendingAdd(C2CSendMsgAO packet, Runnable afterRegistered) {
        try {
            C2CMsgRetryEvent retryEvent = buildRetryEvent(packet);
            // ch08压力：手写 JSON 替代 hutool 反射序列化（8K 火焰图：重试登记序列化 ~5% CPU）
            String jsonValue = com.xzll.connect.util.FastJson.c2cRetryEvent(retryEvent);
            String compressed = CompressionUtil.compressToBase64(jsonValue);
            long executeTime = System.currentTimeMillis() + retryDelays[0] * 1000L;
            return new PendingAdd(packet.getMsgId(), executeTime, compressed, afterRegistered,
                    packet.getToUserId() == null ? 0 : packet.getToUserId().hashCode());
        } catch (Exception e) {
            log.error("{}构建重试事件失败 - clientMsgId: {}, msgId: {}",
                    TAG, packet.getClientMsgId(), packet.getMsgId(), e);
            return null;
        }
    }

    /** v21 内存模式：构建事件并入队（无压缩/无 Redis）；返回 false=队列满 */
    private boolean buildAndOfferMemory(C2CSendMsgAO packet) {
        try {
            C2CMsgRetryEvent retryEvent = buildRetryEvent(packet);
            long executeTime = System.currentTimeMillis() + retryDelays[0] * 1000L;
            return memoryQueue.offer(packet.getMsgId(), retryEvent, packet, executeTime);
        } catch (Exception e) {
            log.error("{}构建内存重试事件失败 - clientMsgId: {}, msgId: {}",
                    TAG, packet.getClientMsgId(), packet.getMsgId(), e);
            return true; // 构建失败按已登记处理（走推送回调，不阻断投递）
        }
    }

    /**
     * v13：批刷一次登记缓冲（flusher 周期调用；package-private 便于单测）。返回本次登记条数。
     * 批量 Lua 失败降级逐条同步登记；无论成功与否，推送回调都在登记确认后执行。
     */
    /**
     * ch08 §12.20：每轮 drain-until-empty（≤16 批×250=4000 条），排空速率 ≥ 32K 条/s，
     * 兜住单机 10K-20K msg/s 的登记量；排空后本轮立即返回。
     */
    void drainAddBatchBounded() {
        int guard = 0;
        while (!addBuffer.isEmpty() && guard++ < 16) {
            if (flushAddBatchOnce() == 0) {
                break;
            }
        }
    }

    int flushAddBatchOnce() {
        if (addBuffer.isEmpty()) {
            return 0;
        }
        List<PendingAdd> batch = new ArrayList<>(ADD_BATCH_MAX);
        while (batch.size() < ADD_BATCH_MAX) {
            PendingAdd p = addBuffer.poll();
            if (p == null) {
                break;
            }
            addBufferSize.decrementAndGet();
            batch.add(p);
        }
        if (batch.isEmpty()) {
            return 0;
        }
        try {
            Object[] argv = new Object[batch.size() * 3];
            for (int i = 0; i < batch.size(); i++) {
                PendingAdd p = batch.get(i);
                argv[i * 3] = p.msgId;
                argv[i * 3 + 1] = String.valueOf(p.executeTime);
                argv[i * 3 + 2] = p.compressed;
            }
            redissonUtils.executeLuaScriptAsLongUseStringCodec(
                addToRetryQueueBatchScript,
                Arrays.asList(
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_QUEUE,
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_INDEX,
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_DELIVERED
                ),
                argv
            );
        } catch (Exception e) {
            log.error("{}批量登记失败({}条)，降级逐条同步登记 - {}", TAG, batch.size(), e.getMessage());
            for (PendingAdd p : batch) {
                syncAddCore(p);
            }
        }
        // 登记已确认落库（或已降级完成）：按 R09 执行推送回调。
        // ch08 §12.20：回调改投递池并行执行——原在单线程 flusher 内串行推送，单机 5K 实测
        // addBuffer 积压至 65536 上限（65536/4757≈13.8s，与 DeliveryP50 16.4s 吻合），
        // 83% 推送排队 16s+。池拒绝（罕见）回退当前线程串行，推送绝不丢。
        // ch08 §12.21：按接收方条带提交（同接收方严格 FIFO——条带单线程；
        // 条带满时执行器内部回退提交线程直跑，保执行让出严格序）
        for (PendingAdd p : batch) {
            if (p.afterRegistered != null) {
                deliveryStripeExecutor.executeByHash(p.stripeKey, () -> {
                    try {
                        p.afterRegistered.run();
                    } catch (Exception ex) {
                        log.error("{}推送回调执行异常（登记已在队列，扫描器兜底重推） - msgId: {}",
                                TAG, p.msgId, ex);
                    }
                });
            }
        }
        return batch.size();
    }

    /** v13：同步登记单条（缓冲溢出/批量失败降级路径；压缩数据已就绪） */
    private void syncAddCore(PendingAdd p) {
        try {
            redissonUtils.executeLuaScriptAsLongUseStringCodec(
                addToRetryQueueScript,
                Arrays.asList(
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_QUEUE,
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_INDEX,
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_DELIVERED + ":" + p.msgId
                ),
                p.compressed,
                String.valueOf(p.executeTime),
                p.msgId
            );
        } catch (Exception e) {
            log.error("{}同步登记重试条目异常 - msgId: {}", TAG, p.msgId, e);
        }
    }
    
    /**
     * 定时扫描延迟队列
     * 扫描"到期消息"（执行时间戳 <= 当前时间的消息）
     * 
     * 说明：
     * - "到期消息"：指执行时间戳（score）小于等于当前时间的消息
     * - 例如：消息在 10:00:00 添加到队列，延迟 5 秒，执行时间戳为 10:00:05
     * - 当定时任务在 10:00:05 及之后执行时，该消息就是"到期消息"
     * - 使用 ZRANGEBYSCORE 只获取到期的消息，性能极高（O(log N + M)，M是到期消息数）
     * - 使用 LIMIT 限制每次处理的消息数量，避免一次性处理太多消息导致系统压力过大
     * - 扫描间隔可通过配置项 im-server.c2c.retry.scan-interval 配置（单位：毫秒，默认1000ms）
     */
    @Scheduled(fixedRateString = "${im-server.c2c.retry.scan-interval:1000}")
    public void scanRetryQueue() {
        if (!retryEnabled) {
            return;
        }
        // v21 内存模式：认领即移除（与 Redis 版"认领即 ZREM"语义一致），
        // dack 与扫描并发时先到先得，另一方拿到空——不产生幽灵条目。
        if ("memory".equals(retryStore)) {
            scanMemoryQueue();
            return;
        }
        try {
            long currentTime = System.currentTimeMillis();
            
            // 步骤1：从ZSet原子认领到期的msgId列表（认领即移除，避免多实例重复处理）
            List<String> expiredMsgIds = redissonUtils.executeLuaScriptAsStringListUseStringCodec(
                claimRetryMessagesScript,
                Collections.singletonList(ImConstant.RedisKeyConstant.C2C_MSG_RETRY_QUEUE),
                String.valueOf(currentTime),
                String.valueOf(batchSize)
            );
            
            if (expiredMsgIds == null || expiredMsgIds.isEmpty()) {
                return; // 没有到期的消息，直接返回
            }
            
            int processedCount = expiredMsgIds.size();
            log.debug("{}扫描到{}条到期消息（本次处理上限: {}）", TAG, processedCount, batchSize);
            
            // 如果达到批量上限，记录警告（可能有更多消息待处理）
            if (processedCount >= batchSize) {
                log.warn("{}本次扫描达到批量上限{}，可能还有更多到期消息待处理，将在下次扫描时处理", 
                    TAG, batchSize);
            }
            
            // 步骤2：从Hash批量获取完整数据（LZ4压缩，减少50-70%体积）
            // 使用StringCodec读取Lua脚本写入的数据
            Map<String, String> compressedDataMap = redissonUtils.batchGetHashWithStringCodec(
                ImConstant.RedisKeyConstant.C2C_MSG_RETRY_INDEX, 
                new ArrayList<>(expiredMsgIds)
            );
            
            // 步骤3：解压并解析消息，按toUserId分组
            Map<String, List<C2CMsgRetryEvent>> groupedByUserId = expiredMsgIds.stream()
                .map(msgId -> {
                    try {
                        String compressedData = compressedDataMap.get(msgId);
                        if (compressedData == null) {
                            log.warn("{}消息数据不存在 - msgId: {}", TAG, msgId);
                            return null;
                        }
                        
                        // LZ4解压
                        String jsonValue = CompressionUtil.decompressFromBase64(compressedData);
                        
                        // JSON解析
                        C2CMsgRetryEvent retryEvent = JSONUtil.toBean(jsonValue, C2CMsgRetryEvent.class);
                        // 保存msgId，用于从ZSet和Hash删除
                        retryEvent.setMsgId(msgId);
                        
                        return retryEvent;
                    } catch (Exception e) {
                        log.error("{}解析到期消息异常 - msgId: {}", TAG, msgId, e);
                        return null;
                    }
                })
                .filter(Objects::nonNull)
                .collect(Collectors.groupingBy(C2CMsgRetryEvent::getToUserId));
            
            log.debug("{}按用户分组完成，共{}个用户，{}条消息", TAG, groupedByUserId.size(), processedCount);
            
            // 按用户分组批量处理
            for (Map.Entry<String, List<C2CMsgRetryEvent>> entry : groupedByUserId.entrySet()) {
                String toUserId = entry.getKey();
                List<C2CMsgRetryEvent> userRetryEvents = entry.getValue();
                
                // 异步处理每个用户的消息（避免阻塞定时任务）
                CompletableFuture.runAsync(() -> {
                    processRetryBatch(toUserId, userRetryEvents);
                }, retryExecutor);
            }
        } catch (Exception e) {
            log.error("{}扫描延迟队列异常", TAG, e);
        }
    }
    
    /**
     * v21 内存模式扫描：认领到期条目 → 按 toUserId 分组 → 复用既有重推/转离线语义。
     * 与 Redis 版差异：条目存活即"未 dack"（认领即移除），无需 INDEX 反查。
     */
    private void scanMemoryQueue() {
        List<InMemoryRetryQueue.Entry> due = memoryQueue.claimDue(System.currentTimeMillis(), batchSize);
        if (due.isEmpty()) {
            return;
        }
        if (due.size() >= batchSize) {
            log.warn("{}内存队列本次扫描达到批量上限{}，剩余条目下轮处理", TAG, batchSize);
        }
        // 按 toUserId 分组复用既有批处理（在线判定/重推/转离线全链一致）
        java.util.Map<String, List<InMemoryRetryQueue.Entry>> grouped = new java.util.HashMap<>();
        for (InMemoryRetryQueue.Entry e : due) {
            grouped.computeIfAbsent(e.event.getToUserId(), k -> new ArrayList<>()).add(e);
        }
        for (java.util.Map.Entry<String, List<InMemoryRetryQueue.Entry>> g : grouped.entrySet()) {
            List<InMemoryRetryQueue.Entry> entries = g.getValue();
            retryExecutor.execute(() -> processRetryBatchMemory(g.getKey(), entries));
        }
    }

    /** 内存模式按用户批处理：语义对齐 processRetryBatch，条目存活性由认领即移除保证 */
    private void processRetryBatchMemory(String toUserId, List<InMemoryRetryQueue.Entry> entries) {
        try {
            Channel targetChannel = LocalChannelManager.getChannelByUserId(toUserId);
            String userStatus = redissonUtils.getHash(
                ImConstant.RedisKeyConstant.LOGIN_STATUS_PREFIX, toUserId);
            boolean onlineStatus = Objects.equals(
                ImConstant.UserStatus.ON_LINE.getValue().toString(), userStatus);
            boolean localOnline = targetChannel != null && onlineStatus;

            for (InMemoryRetryQueue.Entry entry : entries) {
                C2CMsgRetryEvent retryEvent = entry.event;
                try {
                    if (retryEvent.getRetryCount() >= maxRetries) {
                        markAsOffline(retryEvent);
                        continue;
                    }
                    if (localOnline) {
                        sendProtoMsg(targetChannel, retryEvent);
                        requeueMemory(entry);
                    } else {
                        // 不在线（含跨节点在线——重推由接收方所在实例的登记负责，
                        // 本实例不代发，转离线由持久层补拉兜底）
                        markAsOffline(retryEvent);
                    }
                } catch (Exception e) {
                    log.error("{}内存重推处理异常 - msgId: {}", TAG, retryEvent.getMsgId(), e);
                }
            }
        } catch (Exception e) {
            log.error("{}内存模式批处理异常 - toUserId: {}", TAG, toUserId, e);
        }
    }

    /** 内存模式：重推后登记下次重试（达上限转离线） */
    private void requeueMemory(InMemoryRetryQueue.Entry entry) {
        C2CMsgRetryEvent retryEvent = entry.event;
        int nextRetryCount = retryEvent.getRetryCount() + 1;
        retryEvent.setRetryCount(nextRetryCount);
        if (nextRetryCount >= retryDelays.length) {
            markAsOffline(retryEvent);
            return;
        }
        long nextDelayMs = retryDelays[Math.min(nextRetryCount, retryDelays.length - 1)] * 1000L;
        memoryQueue.requeue(entry, System.currentTimeMillis() + nextDelayMs);
    }

    /**
     * 批量处理重试（按用户分组）
     * 优化：同一用户的消息只检查一次在线状态，只查找一次 Channel，然后批量发送
     */
    private void processRetryBatch(String toUserId, List<C2CMsgRetryEvent> retryEvents) {
        if (retryEvents == null || retryEvents.isEmpty()) {
            return;
        }
        
        try {
            // 1. 统一检查接收人是否在线（只检查一次）
            // ch08批B3(R08)：增加跨节点在线判定——重试消息可能被任意节点认领，
            // 此前"本地无 Channel 即判离线"会把在其他节点在线的用户误转离线消息。
            Channel targetChannel = LocalChannelManager.getChannelByUserId(toUserId);
            String userStatus = redissonUtils.getHash(
                ImConstant.RedisKeyConstant.LOGIN_STATUS_PREFIX, 
                toUserId
            );
            String routeAddress = redissonUtils.getHash(
                ImConstant.RedisKeyConstant.ROUTE_PREFIX, toUserId);
            
            boolean onlineStatus = Objects.equals(
                ImConstant.UserStatus.ON_LINE.getValue().toString(), userStatus);
            boolean localOnline = targetChannel != null && onlineStatus;
            boolean remoteOnline = !localOnline && onlineStatus
                && routeAddress != null
                && !Objects.equals(routeAddress, com.xzll.common.util.NettyAttrUtil.getIpPortStr());
            
            // 2. 批量处理消息
            List<C2CMsgRetryEvent> needRetry = new ArrayList<>();
            List<C2CMsgRetryEvent> needOffline = new ArrayList<>();
            boolean remote = remoteOnline;
            
            for (C2CMsgRetryEvent retryEvent : retryEvents) {
                try {
                    // 2.1 检查是否已收到客户端ACK（使用 msgId 作为 Hash 的 key）
                    // 使用StringCodec读取Lua脚本写入的数据
                    String indexValue = redissonUtils.getHashWithStringCodec(
                        ImConstant.RedisKeyConstant.C2C_MSG_RETRY_INDEX, 
                        retryEvent.getMsgId()
                    );
                    if (indexValue == null) {
                        log.debug("{}消息已收到客户端ACK，取消重试 - clientMsgId: {}, msgId: {}", 
                            TAG, retryEvent.getClientMsgId(), retryEvent.getMsgId());
                        continue; // 已收到ACK，跳过
                    }
                    
                    // 2.2 检查重试次数
                    if (retryEvent.getRetryCount() >= maxRetries) {
                        log.warn("{}消息重试超过{}次，改为离线消息 - clientMsgId: {}, msgId: {}", 
                            TAG, maxRetries, retryEvent.getClientMsgId(), retryEvent.getMsgId());
                        needOffline.add(retryEvent);
                        continue;
                    }
                    
                    // 2.3 根据在线状态分类
                    if (localOnline || remoteOnline) {
                        needRetry.add(retryEvent);
                    } else {
                        log.warn("{}重试时接收人已离线，改为离线消息 - clientMsgId: {}, msgId: {}", 
                            TAG, retryEvent.getClientMsgId(), retryEvent.getMsgId());
                        needOffline.add(retryEvent);
                    }
                } catch (Exception e) {
                    log.error("{}处理重试事件异常 - clientMsgId: {}, msgId: {}", 
                        TAG, retryEvent.getClientMsgId(), retryEvent.getMsgId(), e);
                }
            }
            
            // 3. 批量发送需要重试的消息（同一用户，批量发送）
            // ch08批B3(R08)：本地在线 → 本地推送；仅远程在线 → gRPC 代发到所在节点
            if (!needRetry.isEmpty() && targetChannel != null) {
                log.info("{}批量重试发送消息 - toUserId: {}, 消息数: {}", TAG, toUserId, needRetry.size());
                for (C2CMsgRetryEvent retryEvent : needRetry) {
                    sendProtoMsg(targetChannel, retryEvent);
                    requeueForNextRetry(retryEvent);
                }
            } else if (!needRetry.isEmpty() && remote) {
                log.info("{}批量重试（跨节点gRPC代发） - toUserId: {}, 消息数: {}, route: {}",
                    TAG, toUserId, needRetry.size(), routeAddress);
                for (C2CMsgRetryEvent retryEvent : needRetry) {
                    forwardViaGrpc(retryEvent, routeAddress);
                    requeueForNextRetry(retryEvent);
                }
            }

            // 4. 批量标记为离线消息
            if (!needOffline.isEmpty()) {
                log.info("{}批量标记为离线消息 - toUserId: {}, 消息数: {}", TAG, toUserId, needOffline.size());
                for (C2CMsgRetryEvent retryEvent : needOffline) {
                    markAsOffline(retryEvent);
                }
            }
        } catch (Exception e) {
            log.error("{}批量处理重试异常 - toUserId: {}, 消息数: {}", TAG, toUserId, retryEvents.size(), e);
        }
    }

    /**
     * ch08批B3(R08)：重推后登记下次重试（达上限转离线）。从 processRetryBatch 抽取，本地/远程共用。
     */
    private void requeueForNextRetry(C2CMsgRetryEvent retryEvent) {
        // 更新重试次数
        int nextRetryCount = retryEvent.getRetryCount() + 1;
        retryEvent.setRetryCount(nextRetryCount);
        retryEvent.setCreateTime(LocalDateTime.now().format(DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss")));

        // 【关键修复】检查是否还有下次重试的延迟配置
        // 如果nextRetryCount超出数组范围，说明这是最后一次重试
        if (nextRetryCount >= retryDelays.length) {
            log.warn("{}消息已达最大重试次数（{}次），标记为离线消息 - clientMsgId: {}, msgId: {}",
                TAG, nextRetryCount, retryEvent.getClientMsgId(), retryEvent.getMsgId());

            // 1. 从延迟队列中移除
            redissonUtils.executeLuaScriptAsLongUseStringCodec(
                removeFromRetryQueueScript,
                Arrays.asList(
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_QUEUE,
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_INDEX,
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_DELIVERED + ":" + retryEvent.getMsgId()
                ),
                retryEvent.getMsgId()
            );

            // 2. 标记为离线消息
            markAsOffline(retryEvent);
            return; // 不再添加到延迟队列
        }

        // 计算下次执行时间
        long executeTime = System.currentTimeMillis() + retryDelays[nextRetryCount] * 1000;

        // 使用Lua脚本原子性重新添加（StringCodec性能更优）
        String jsonValue = JSONUtil.toJsonStr(retryEvent);
        String compressedValue = CompressionUtil.compressToBase64(jsonValue);
        redissonUtils.executeLuaScriptAsLongUseStringCodec(
            addToRetryQueueScript,
            Arrays.asList(
                ImConstant.RedisKeyConstant.C2C_MSG_RETRY_QUEUE,
                ImConstant.RedisKeyConstant.C2C_MSG_RETRY_INDEX,
                ImConstant.RedisKeyConstant.C2C_MSG_RETRY_DELIVERED + ":" + retryEvent.getMsgId()
            ),
            compressedValue,
            String.valueOf(executeTime),
            retryEvent.getMsgId()
        );

        log.debug("{}消息重试成功，已添加下次重试任务 - clientMsgId: {}, msgId: {}, 重试次数: {}, 下次延迟: {}s",
            TAG, retryEvent.getClientMsgId(), retryEvent.getMsgId(), nextRetryCount, retryDelays[nextRetryCount]);
    }

    /**
     * ch08批B3(R08)：跨节点代发——接收方在其他节点在线时，经既有 transferC2CMsg 通道转发重推。
     * v21：阻塞 stub 改 async——重推高峰时 20 线程全被 500ms 转发攥死（容量 ~40/s/节点）。
     * async 后线程即发即释；失败语义不变（转发失败的条目由孤儿对账 60s 内重新入队兜底）。
     */
    private void forwardViaGrpc(C2CMsgRetryEvent retryEvent, String routeAddress) {
        try {
            String targetIp = NettyAttrUtil.getIpStr(routeAddress);
            int targetPort = grpcClientConfig.getDefaultPort();
            SmartGrpcClientManager.GrpcStubWrapper stubWrapper = grpcClientManager.getStubByIP(targetIp, targetPort);
            MessageServiceGrpc.MessageServiceStub asyncStub = MessageServiceGrpc.newStub(
                stubWrapper.getChannelInfo().getChannel()).withDeadlineAfter(250, java.util.concurrent.TimeUnit.MILLISECONDS);

            C2CSendReq c2cReq = C2CSendReq.newBuilder()
                .setClientMsgId(ProtoConverterUtil.uuidStringToBytes(retryEvent.getClientMsgId()))
                .setMsgId(ProtoConverterUtil.snowflakeStringToLong(retryEvent.getMsgId()))
                .setFrom(ProtoConverterUtil.snowflakeStringToLong(retryEvent.getFromUserId()))
                .setTo(ProtoConverterUtil.snowflakeStringToLong(retryEvent.getToUserId()))
                .setFormat(retryEvent.getMsgFormat() != null ? retryEvent.getMsgFormat() : 1)
                .setContent(retryEvent.getMsgContent() == null ? "" : retryEvent.getMsgContent())
                .setTime(retryEvent.getMsgCreateTime() != null ? retryEvent.getMsgCreateTime() : System.currentTimeMillis())
                .build();
            ImProtoRequest forwardRequest = ImProtoRequest.newBuilder()
                .setType(MsgType.C2C_SEND)
                .setPayload(com.google.protobuf.ByteString.copyFrom(c2cReq.toByteArray()))
                .build();

            asyncStub.transferC2CMsg(forwardRequest, new io.grpc.stub.StreamObserver<WebBaseResponse>() {
                @Override
                public void onNext(WebBaseResponse value) {
                    log.debug("{}跨节点代发完成 - msgId: {}, 目标: {}:{}, code: {}",
                        TAG, retryEvent.getMsgId(), targetIp, targetPort, value.getCode());
                }

                @Override
                public void onError(Throwable t) {
                    log.warn("{}跨节点代发失败（孤儿对账将重新入队） - msgId: {}, error: {}",
                        TAG, retryEvent.getMsgId(), t.getMessage());
                }

                @Override
                public void onCompleted() {
                }
            });
        } catch (Exception e) {
            log.error("{}跨节点代发失败（保留重试队列，等待下轮） - msgId: {}",
                TAG, retryEvent.getMsgId(), e);
        }
    }

    /**
     * ch08批B3(R08)：Hash 孤儿对账——claim（ZREM）后节点崩溃的消息会永久滞留 Hash（ZSet 无索引、
     * 无人扫描）。每 60s 全量比对一次：Hash 存在但 ZSet 无索引的条目按"立即到期"重新入队
     * （业务数据仍在，重新走重推/离线判定；重试次数以载荷内 retryCount 为准）。
     * 量级说明：Hash 仅含"在途未 ACK"消息，正常情况下为小集合，HKEYS 成本可接受。
     */
    @Scheduled(fixedRate = 60_000)
    public void reconcileOrphanHashEntries() {
        if (!retryEnabled) {
            return;
        }
        try {
            Set<String> hashMsgIds = redissonUtils.getHashKeysWithStringCodec(
                ImConstant.RedisKeyConstant.C2C_MSG_RETRY_INDEX);
            if (hashMsgIds == null || hashMsgIds.isEmpty()) {
                return;
            }
            Set<String> zsetMsgIds = redissonUtils.getZSetMembersWithStringCodec(
                ImConstant.RedisKeyConstant.C2C_MSG_RETRY_QUEUE);
            if (zsetMsgIds == null) {
                zsetMsgIds = Collections.emptySet();
            }

            int requeued = 0;
            long now = System.currentTimeMillis();
            // ch08批B3审查(P1-2)：仅回收"足够老"的滞留条目——认领后异步处理期间（Hash 有/ZSet 无）
            // 属正常 in-flight 窗口，立即回收会与在途处理并发造成重复推送。10 分钟远大于全部重试
            // 延迟总和（5s+30s+300s）+ 池排队上限，超龄即认定 claim 后节点崩溃残留。
            final long orphanAgeThresholdMs = 10 * 60 * 1000L;
            for (String msgId : hashMsgIds) {
                if (zsetMsgIds.contains(msgId)) {
                    continue;
                }
                String compressed = redissonUtils.getHashWithStringCodec(
                    ImConstant.RedisKeyConstant.C2C_MSG_RETRY_INDEX, msgId);
                if (compressed == null) {
                    continue;
                }
                try {
                    C2CMsgRetryEvent evt = JSONUtil.toBean(
                        CompressionUtil.decompressFromBase64(compressed), C2CMsgRetryEvent.class);
                    if (evt.getCreateTime() != null) {
                        long age = now - LocalDateTime.parse(evt.getCreateTime(),
                            DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss"))
                            .atZone(java.time.ZoneId.systemDefault()).toInstant().toEpochMilli();
                        if (age < orphanAgeThresholdMs) {
                            continue; // 正常在途窗口
                        }
                    }
                } catch (Exception parseEx) {
                    log.warn("{}孤儿对账载荷解析失败，跳过本轮回收 - msgId: {}", TAG, msgId);
                    continue;
                }
                redissonUtils.executeLuaScriptAsLongUseStringCodec(
                    addToRetryQueueScript,
                    Arrays.asList(
                        ImConstant.RedisKeyConstant.C2C_MSG_RETRY_QUEUE,
                        ImConstant.RedisKeyConstant.C2C_MSG_RETRY_INDEX,
                        ImConstant.RedisKeyConstant.C2C_MSG_RETRY_DELIVERED + ":" + msgId
                    ),
                    compressed,
                    String.valueOf(now),
                    msgId
                );
                requeued++;
            }
            if (requeued > 0) {
                log.warn("{}孤儿对账：{}条 Hash 滞留消息已重新入队（claim 后崩溃残留）", TAG, requeued);
            }
        } catch (Exception e) {
            log.error("{}孤儿对账异常", TAG, e);
        }
    }

    /**
     * 改为离线消息
     */
    private void markAsOffline(C2CMsgRetryEvent retryEvent) {
        try {
            // 1. 删除Hash索引（使用 msgId 作为 Hash 的 key）
            // 使用StringCodec删除Lua脚本写入的数据
            redissonUtils.deleteHashWithStringCodec(ImConstant.RedisKeyConstant.C2C_MSG_RETRY_INDEX, retryEvent.getMsgId());
            
            // 2. 构建离线消息
            C2COffLineMsgAO offLineMsg = C2COffLineMsgAO.builder()
                .clientMsgId(retryEvent.getClientMsgId())
                .fromUserId(retryEvent.getFromUserId())
                .toUserId(retryEvent.getToUserId())
                .msgStatus(MsgStatusEnum.MsgStatus.OFF_LINE.getCode())
                .msgContent(retryEvent.getMsgContent())
                .msgFormat(retryEvent.getMsgFormat())
                .build();
            offLineMsg.setMsgId(retryEvent.getMsgId());
            offLineMsg.setChatId(retryEvent.getChatId());
            offLineMsg.setMsgCreateTime(retryEvent.getMsgCreateTime());
            
            // 3. 发送离线消息
            c2CMsgProvider.offLineMsg(offLineMsg);
            
            log.info("{}消息已改为离线消息 - clientMsgId: {}, msgId: {}", 
                TAG, retryEvent.getClientMsgId(), retryEvent.getMsgId());
        } catch (Exception e) {
            log.error("{}改为离线消息异常 - clientMsgId: {}, msgId: {}", 
                TAG, retryEvent.getClientMsgId(), retryEvent.getMsgId(), e);
        }
    }
    
    /**
     * 构建重试事件
     */
    private C2CMsgRetryEvent buildRetryEvent(C2CSendMsgAO packet) {
        C2CMsgRetryEvent retryEvent = new C2CMsgRetryEvent();
        retryEvent.setClientMsgId(packet.getClientMsgId());
        retryEvent.setMsgId(packet.getMsgId());
        retryEvent.setFromUserId(packet.getFromUserId());
        retryEvent.setToUserId(packet.getToUserId());
        retryEvent.setChatId(packet.getChatId());
        retryEvent.setRetryCount(0);
        retryEvent.setMsgContent(packet.getMsgContent());
        retryEvent.setMsgFormat(packet.getMsgFormat());
        retryEvent.setMsgCreateTime(packet.getMsgCreateTime());
        retryEvent.setMaxRetries(maxRetries);
        retryEvent.setCreateTime(LocalDateTime.now().format(DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss")));
        return retryEvent;
    }
    
    /**
     * 构建推送消息响应
     */
    private C2CMsgPush buildPushMsgResp(C2CMsgRetryEvent retryEvent) {
        return C2CMsgPush.newBuilder()
            .setClientMsgId(ProtoConverterUtil.uuidStringToBytes(retryEvent.getClientMsgId()))
            .setMsgId(ProtoConverterUtil.snowflakeStringToLong(retryEvent.getMsgId()))
            .setFrom(ProtoConverterUtil.snowflakeStringToLong(retryEvent.getFromUserId()))
            .setTo(ProtoConverterUtil.snowflakeStringToLong(retryEvent.getToUserId()))
            .setFormat(retryEvent.getMsgFormat())
            .setContent(retryEvent.getMsgContent())
            .setTime(retryEvent.getMsgCreateTime())
            .build();
    }
    
    /**
     * 发送消息到客户端
     */
    private void sendProtoMsg(Channel channel, C2CMsgRetryEvent retryEvent) {
        try {
            C2CMsgPush pushMsg = buildPushMsgResp(retryEvent);
            
            log.debug("{}【重试发送消息】开始发送消息到客户端 - clientMsgId: {}, msgId: {}, to: {}",
                TAG, retryEvent.getClientMsgId(), retryEvent.getMsgId(), retryEvent.getToUserId());
            
            ImProtoResponse response = ImProtoResponse.newBuilder()
                .setType(MsgType.C2C_MSG_PUSH)
                .setPayload(com.google.protobuf.ByteString.copyFrom(pushMsg.toByteArray()))
                .setCode(ProtoResponseCode.SUCCESS)
                .build();
            
            byte[] bytes = response.toByteArray();
            ByteBuf buf = Unpooled.wrappedBuffer(bytes);
            
            channel.writeAndFlush(new BinaryWebSocketFrame(buf))
                .addListener(future -> {
                    if (future.isSuccess()) {
                        log.debug("{}【重试发送成功】消息发送到客户端成功 - clientMsgId: {}, msgId: {}, to: {}",
                            TAG, retryEvent.getClientMsgId(), retryEvent.getMsgId(), retryEvent.getToUserId());
                    } else {
                        log.warn("{}【重试发送失败】消息发送到客户端失败 - clientMsgId: {}, msgId: {}, to: {}, error: {}",
                            TAG, retryEvent.getClientMsgId(), retryEvent.getMsgId(), retryEvent.getToUserId(), 
                            future.cause() != null ? future.cause().getMessage() : "unknown");
                    }
                });
        } catch (Exception e) {
            log.error("{}【重试发送异常】发送消息异常 - clientMsgId: {}, msgId: {}, to: {}, error: {}", 
                TAG, retryEvent.getClientMsgId(), retryEvent.getMsgId(), retryEvent.getToUserId(), e.getMessage(), e);
        }
    }
}
