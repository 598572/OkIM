package com.xzll.connect.netty.handler;

import com.xzll.grpc.ImProtoRequest;
import io.netty.channel.ChannelHandler;
import io.netty.channel.ChannelHandlerContext;
import io.netty.channel.ChannelInboundHandlerAdapter;
import io.prometheus.client.Counter;
import io.prometheus.client.Histogram;

/**
 * @Author: hzz
 * @Date: 2024/7/3 22:49:07
 * @Description: 业务指标记录
 */
@ChannelHandler.Sharable
public class MetricsHandler extends ChannelInboundHandlerAdapter {
    private static final Counter requests = Counter.build()
            .name("netty_requests_total")
            .help("Total inbound requests.")
            .register();
    private static final Histogram requestLatency = Histogram.build()
            .name("netty_request_latency_seconds")
            .help("Request processing latency in seconds.")
            .buckets(0.001, 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5)
            .register();
    // 按消息类型统计
    private static final Counter msgReceived = Counter.build()
            .name("netty_msg_received_total")
            .help("Messages received by type.")
            .labelNames("msg_type")
            .register();

    @Override
    public void channelRead(ChannelHandlerContext ctx, Object msg) throws Exception {
        requests.inc();
        Histogram.Timer requestTimer = requestLatency.startTimer();
        try {
            // 按消息类型计数
            if (msg instanceof ImProtoRequest) {
                ImProtoRequest proto = (ImProtoRequest) msg;
                msgReceived.labels(proto.getType().name()).inc();
            }
            super.channelRead(ctx, msg);
        } finally {
            requestTimer.observeDuration();
        }
    }
}
