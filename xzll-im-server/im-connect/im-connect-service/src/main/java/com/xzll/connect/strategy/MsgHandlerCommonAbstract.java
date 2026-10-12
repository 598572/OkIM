package com.xzll.connect.strategy;


import cn.hutool.extra.spring.SpringUtil;
import com.xzll.common.constant.ImConstant;
import com.xzll.connect.netty.channel.LocalChannelManager;
import com.xzll.connect.pojo.dto.ReceiveUserDataDTO;
import io.netty.buffer.ByteBuf;
import io.netty.buffer.Unpooled;
import io.netty.channel.Channel;
import io.netty.channel.ChannelFuture;
import io.netty.channel.ChannelFutureListener;
import io.netty.handler.codec.http.websocketx.BinaryWebSocketFrame;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import com.xzll.common.utils.RedissonUtils;

import java.util.Optional;

/**
 * @Author: hzz
 * @Date: 2022/1/20 18:25:30
 * @Description: 消息处理公共封装（仅用于 Protobuf）
 */
public abstract class MsgHandlerCommonAbstract {

    public static Logger log = LoggerFactory.getLogger(MsgHandlerCommonAbstract.class);


    /**
     * 获取接收人信息
     *
     * @param toUserId
     * @param redissonUtils
     * @return
     */
    // ch08批D(P02)审查(P0-1)：路由/状态合并 Lua 已回退——userLogin:server:/userLogin:status: 由
    // executeLuaScriptAsLong 以 Redisson 默认编解码（Kryo 二进制）写入，StringCodec 读必全 miss，
    // 会造成同节点在线判"状态不一致"不推送、跨节点误转离线。两次 getHash（默认编解码）保持现网行为；
    // "2 RTT 合 1"需配合写入侧整体迁移 StringCodec 才能安全实施，登记后续专项。

    public ReceiveUserDataDTO getReceiveUserDataTemplate(String toUserId, RedissonUtils redissonUtils) {
        if (redissonUtils == null) {
            redissonUtils = SpringUtil.getBean(RedissonUtils.class);
        }
        if (null == redissonUtils) {
            return ReceiveUserDataDTO.builder().build();
        }
        ReceiveUserDataDTO build = null;
        try {
            Channel targetChannel = LocalChannelManager.getChannelByUserId(toUserId);
            // v19b→§12.22：路由/状态本地微缓存 TTL 300ms→2s——万级下 Redis getHash 次数
            // 随速率线性涨（10K≈10K gets/s），压投递条带容量。缓存仅覆盖 Redis 侧的
            // status/route（targetChannel 每次实时查）；2s 陈旧窗口内接收方掉线的误推
            // 走推送失败→重试队列兜底，不丢消息。
            String cacheKey = toUserId;
            RouteCacheEntry cached = ROUTE_CACHE.get(cacheKey);
            long now = System.nanoTime();
            if (cached != null && now - cached.expireAtNanos < 0) {
                build = ReceiveUserDataDTO.builder()
                        .channelIdByUserId(targetChannel != null ? targetChannel.id().asLongText() : null)
                        .targetChannel(targetChannel)
                        .userStatus(cached.userStatus)
                        .routeAddress(cached.routeAddress)
                        .build();
                return Optional.ofNullable(build).orElse(ReceiveUserDataDTO.builder().build());
            }
            String ipPort = redissonUtils.getHash(ImConstant.RedisKeyConstant.ROUTE_PREFIX, toUserId);
            String userStatus = redissonUtils.getHash(ImConstant.RedisKeyConstant.LOGIN_STATUS_PREFIX, toUserId);
            ROUTE_CACHE.put(cacheKey, new RouteCacheEntry(ipPort, userStatus, now + ROUTE_CACHE_TTL_NANOS));
            if (ROUTE_CACHE.size() > ROUTE_CACHE_MAX) {
                ROUTE_CACHE.clear(); // 简单防膨胀：路由条目上限=用户量级，超限整体重建
            }
            build = ReceiveUserDataDTO.builder()
                    .channelIdByUserId(targetChannel != null ? targetChannel.id().asLongText() : null)
                    .targetChannel(targetChannel)
                    .userStatus(userStatus)
                    .routeAddress(ipPort)
                    .build();
        } catch (Exception e) {
            log.error("getReceiveUserData_获取接收者信息失败 toUserId:{},e:", toUserId, e);
        }
        return Optional.ofNullable(build).orElse(ReceiveUserDataDTO.builder().build());
    }

    // ===== v19b：路由微缓存 =====
    // v20（10K 实测教训）：TTL 2s→10s——Redis 单实例在 10K/s 下 Lua 已顶满，hget 是剩余大頭之一；
    // 10s 窗口内接收方掉线的误推由"推送失败→重试队列兜底"消化，不丢消息。
    private static final long ROUTE_CACHE_TTL_NANOS = 10_000_000_000L;
    private static final int ROUTE_CACHE_MAX = 20000;
    private static final java.util.concurrent.ConcurrentHashMap<String, RouteCacheEntry> ROUTE_CACHE =
            new java.util.concurrent.ConcurrentHashMap<>();

    private static final class RouteCacheEntry {
        final String routeAddress;
        final String userStatus;
        final long expireAtNanos;

        RouteCacheEntry(String routeAddress, String userStatus, long expireAtNanos) {
            this.routeAddress = routeAddress;
            this.userStatus = userStatus;
            this.expireAtNanos = expireAtNanos;
        }
    }


    /**
     * Protobuf 消息发送
     *
     * @param tag          日志标签
     * @param targetChannel 目标通道
     * @param protoBytes    Protobuf 序列化后的字节数组
     */
    protected void sendProtoMsg(String tag, Channel targetChannel, byte[] protoBytes) {
        ByteBuf buf = Unpooled.wrappedBuffer(protoBytes);
        ChannelFuture future = targetChannel.writeAndFlush(new BinaryWebSocketFrame(buf));
        future.addListener((ChannelFutureListener) channelFuture -> {
            if (channelFuture.isSuccess()) {
                // ch08批A(P01)：逐消息成功日志降 DEBUG；失败仍 ERROR
                log.debug((tag + "Protobuf消息发送结果:{}"), channelFuture.isDone());
            } else {
                log.error((tag + "Protobuf消息发送失败:{}"), channelFuture.cause() != null ? channelFuture.cause().getMessage() : "unknown", channelFuture.cause());
            }
        });
    }

}
