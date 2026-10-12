package com.xzll.connect.netty.handler;

import io.netty.channel.ChannelHandler;
import io.netty.channel.ChannelHandlerContext;
import io.netty.channel.ChannelInboundHandlerAdapter;
import io.netty.handler.codec.http.websocketx.BinaryWebSocketFrame;
import io.netty.handler.codec.http.websocketx.PingWebSocketFrame;
import io.netty.handler.codec.http.websocketx.PongWebSocketFrame;
import io.netty.handler.codec.http.websocketx.TextWebSocketFrame;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

import com.xzll.connect.metrics.ConnectMetrics;

import java.net.InetSocketAddress;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;

/**
 * 流量控制处理器 - CH08 根因修复：本地内存版
 *
 * 修复背景：原实现把每条消息的流控检查（限流读取/频率/带宽/计数）全部做成
 * 同步 Redis 往返，且运行在 Netty event loop 上——每条消息 1-6 次 Redis RTT
 * 把 worker 线程串行化（实测单节点 c2c 300-400 条/s 饱和断崖的根因之一）；
 * 且限流判断只覆盖 TextWebSocketFrame，对 protobuf 主流量纯付出零收益。
 *
 * 新实现：全部计数本地内存（秒窗原子计数），零网络 I/O；
 * 限流为节点本地语义（多节点下各节点独立限流，阈值按节点容量理解）。
 */
@Slf4j
@Component
@ChannelHandler.Sharable
public class FlowControlHandler extends ChannelInboundHandlerAdapter {

    // ============= 配置参数 =============

    // 每秒最大消息数（单节点）
    @Value("${im.netty.flow-control.max-messages-per-second:10000}")
    private int maxMessagesPerSecond;

    // 单条消息最大字节数
    @Value("${im.netty.flow-control.max-message-size:20480}") // ch08批B3审查(P1-6)：默认对齐 >10KB 帧硬限，防合法消息触发 IP 封禁
    private int maxMessageSize;

    // 每秒最大字节数（带宽控制）
    @Value("${im.netty.flow-control.max-bytes-per-second:102400}")
    private long maxBytesPerSecond;

    // 限流时间（秒，本地内存版）
    @Value("${im.netty.flow-control.throttle-duration-minutes:1}")
    private int throttleDurationMinutes;

    // ============= 本地内存状态 =============

    /** 秒窗计数：key = ip + "@" + 秒窗序号 */
    private final ConcurrentHashMap<String, long[]> windowCounters = new ConcurrentHashMap<>();
    /** 被限流 IP：key = ip，value = 限流截止时间（epoch ms） */
    private final ConcurrentHashMap<String, Long> throttledUntil = new ConcurrentHashMap<>();

    /** 上次窗口清理时间（避免每次消息都触发清理） */
    private volatile long lastCleanupMs = System.currentTimeMillis();

    @Override
    public void channelRead(ChannelHandlerContext ctx, Object msg) throws Exception {
        String clientIp = getClientIp(ctx);

        // ch08批B3(R11)：心跳/pong 帧不参与限流计数，直接放行
        if (msg instanceof PingWebSocketFrame || msg instanceof PongWebSocketFrame) {
            super.channelRead(ctx, msg);
            return;
        }

        if (isThrottled(clientIp)) {
            ConnectMetrics.FLOW_CONTROL_DROPPED.labels("已被限流").inc();
            log.debug("IP被限流，丢弃消息：{}", clientIp);
            io.netty.util.ReferenceCountUtil.release(msg); // ch08批B3(R11)：丢弃必须释放引用
            return;
        }

        // ch08批B3(R11)：系统主流量为 Protobuf Binary 帧，原实现只统计 Text（而 Text 已被
        // WebSocketServerHandler 直接 close），流控对真实流量完全空转。现按帧 content 可读字节统一计数。
        Integer messageSize = null;
        if (msg instanceof TextWebSocketFrame) {
            messageSize = ((TextWebSocketFrame) msg).text().getBytes().length;
        } else if (msg instanceof BinaryWebSocketFrame) {
            messageSize = ((BinaryWebSocketFrame) msg).content().readableBytes();
        }

        if (messageSize != null) {
            if (messageSize > maxMessageSize) {
                ConnectMetrics.FLOW_CONTROL_DROPPED.labels("消息过大").inc();
                log.warn("消息大小超过限制，丢弃该消息（不封禁 IP）：IP={}, 大小={}字节, 限制={}字节",
                        clientIp, messageSize, maxMessageSize);
                // ch08批B3审查(P1-6)：超大消息只丢弃当前帧不封禁 IP——NAT 场景按 IP 封禁会误伤所有共享出口用户
                io.netty.util.ReferenceCountUtil.release(msg); // ch08批B3(R11)：释放引用防泄漏
                return;
            }

            if (!checkAndUpdateFlow(clientIp, messageSize)) {
                ConnectMetrics.FLOW_CONTROL_DROPPED.labels("消息频率/带宽超限").inc();
                log.warn("消息频率/带宽超过限制，限流处理：IP={}", clientIp);
                throttleIp(clientIp, "消息频率/带宽超限");
                io.netty.util.ReferenceCountUtil.release(msg); // ch08批B3(R11)：释放引用防泄漏
                return;
            }

            maybeCleanup();
        }

        super.channelRead(ctx, msg);
    }

    @Override
    public void exceptionCaught(ChannelHandlerContext ctx, Throwable cause) throws Exception {
        String clientIp = getClientIp(ctx);
        log.error("流量控制处理器异常：{}", clientIp, cause);
        super.exceptionCaught(ctx, cause);
    }

    /**
     * 本地秒窗流控：检查并原子更新（消息数 + 字节数）。
     * 返回 false 表示超限（调用方应限流）。
     */
    private boolean checkAndUpdateFlow(String ip, int messageSize) {
        long nowSec = System.currentTimeMillis() / 1000;
        String key = ip + "@" + nowSec;
        long[] counters = windowCounters.computeIfAbsent(key,
                k -> new long[2]); // [0]=消息数 [1]=字节数
        synchronized (counters) {
            if (counters[0] + 1 > maxMessagesPerSecond) {
                return false;
            }
            if (counters[1] + messageSize > maxBytesPerSecond) {
                return false;
            }
            counters[0]++;
            counters[1] += messageSize;
            return true;
        }
    }

    /** 周期性清理过期秒窗与已解除的限流标记（每 ~5000 条消息触发一次，成本可忽略） */
    private void maybeCleanup() {
        long now = System.currentTimeMillis();
        if (now - lastCleanupMs < 5000) {
            return;
        }
        lastCleanupMs = now;
        long cutoffSec = now / 1000 - 2;
        windowCounters.entrySet().removeIf(e -> {
            int at = e.getKey().lastIndexOf('@');
            if (at < 0) {
                return true;
            }
            try {
                return Long.parseLong(e.getKey().substring(at + 1)) < cutoffSec;
            } catch (NumberFormatException nfe) {
                return true;
            }
        });
        throttledUntil.entrySet().removeIf(e -> e.getValue() < now);
    }

    private boolean isThrottled(String ip) {
        Long until = throttledUntil.get(ip);
        if (until == null) {
            return false;
        }
        if (until < System.currentTimeMillis()) {
            throttledUntil.remove(ip);
            return false;
        }
        return true;
    }

    private void throttleIp(String ip, String reason) {
        long until = System.currentTimeMillis() + throttleDurationMinutes * 60_000L;
        throttledUntil.put(ip, until);
        log.info("IP被本地限流：{}, 原因：{}, 限流时长：{}分钟", ip, reason, throttleDurationMinutes);
    }

    private String getClientIp(ChannelHandlerContext ctx) {
        InetSocketAddress remote = (InetSocketAddress) ctx.channel().remoteAddress();
        return remote == null ? "unknown" : remote.getAddress().getHostAddress();
    }
}
