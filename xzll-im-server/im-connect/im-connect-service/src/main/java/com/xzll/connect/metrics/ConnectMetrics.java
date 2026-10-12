package com.xzll.connect.metrics;

import io.prometheus.client.Counter;
import io.prometheus.client.Gauge;
import io.prometheus.client.Histogram;

/**
 * im-connect 压测监控指标（集中定义）
 * 各 Handler 通过静态方法调用，一行代码即可埋点
 */
public final class ConnectMetrics {

    private ConnectMetrics() {}

    // ============= 消息分发指标 =============

    /** 消息处理错误计数，label: msg_type, source(client/grpc) */
    public static final Counter DISPATCH_ERRORS = Counter.build()
            .name("im_dispatch_errors_total")
            .help("Message dispatch errors.")
            .labelNames("msg_type", "source")
            .register();

    /** 消息处理耗时，label: msg_type, source(client/grpc) */
    public static final Histogram DISPATCH_DURATION = Histogram.build()
            .name("im_dispatch_duration_seconds")
            .help("Message dispatch duration.")
            .labelNames("msg_type", "source")
            .buckets(0.001, 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5)
            .register();

    // ============= MQ 生产者指标（ch08 批E：万级QPS元凶定位） =============

    /** MQ 异步发送往返（ws-biz 提交 → broker 回调）直方图，label: result(ok/failed) */
    public static final Histogram MQ_SEND_ROUNDTRIP = Histogram.build()
            .name("im_mq_send_roundtrip_ms")
            .help("Async MQ send round trip from submit to broker callback (ms).")
            .labelNames("result")
            .buckets(1, 5, 10, 25, 50, 100, 250, 500, 1000, 2500, 5000, 10000, 30000)
            .register();

    /** MQ 异步在途闸当前占用（零等待闸，满则快速失败） */
    public static final Gauge MQ_SEND_INFLIGHT = Gauge.build()
            .name("im_mq_send_inflight")
            .help("Current in-flight async MQ sends gated before the producer.")
            .register();

    /** MQ 异步在途闸快速拒绝计数 */
    public static final Counter MQ_SEND_REJECTED = Counter.build()
            .name("im_mq_send_rejected_total")
            .help("Async MQ sends rejected by the local in-flight gate.")
            .register();

    // ============= 入口 MQ 微批量指标（ch08 §12.17） =============

    /** 每次 flush 的批量大小（条/批）直方图 */
    public static final Histogram MQ_INGRESS_BATCH_SIZE = Histogram.build()
            .name("im_mq_ingress_batch_size")
            .help("Messages per ingress micro-batch flush.")
            .buckets(1, 2, 4, 8, 16, 32, 64, 128, 200)
            .register();

    /** 批量 flush 结果计数，label: result(ok/fail) */
    public static final Counter MQ_INGRESS_BATCHES = Counter.build()
            .name("im_mq_ingress_batches_total")
            .help("Ingress micro-batch flush outcomes.")
            .labelNames("result")
            .register();

    /** 消息在入口聚合缓冲中的等待时长（提交→批量 flush，尾部归因分段①） */
    public static final Histogram MQ_INGRESS_WAIT_MS = Histogram.build()
            .name("im_mq_ingress_wait_ms")
            .help("Time a message waits in the ingress aggregator before flush.")
            .buckets(1, 5, 10, 25, 50, 100, 250, 500, 1000, 2500)
            .register();

    /** 分段①：消息入队→被 flush 线程 drain（排队在聚合缓冲的时长） */
    public static final Histogram MQ_INGRESS_WAIT_DRAIN_MS = Histogram.build()
            .name("im_mq_ingress_wait_drain_ms")
            .help("Segment A: enqueue until drained by flusher.")
            .buckets(1, 5, 10, 25, 50, 100, 250, 500, 1000, 2500)
            .register();

    /** 分段②：drain→broker 回调确认（异步批量发送 RT） */
    public static final Histogram MQ_INGRESS_WAIT_SEND_MS = Histogram.build()
            .name("im_mq_ingress_wait_send_ms")
            .help("Segment B: drained until broker callback.")
            .buckets(1, 5, 10, 25, 50, 100, 250, 500, 1000, 2500)
            .register();

    /** 聚合缓冲区当前存量（等待窗口 flush 的消息数） */
    public static final Gauge MQ_INGRESS_BUFFER_SIZE = Gauge.build()
            .name("im_mq_ingress_buffer_size")
            .help("Messages currently buffered in the ingress aggregator.")
            .register();

    /** 投递分支计数（单机化后投递归因），label: branch(local/offline/forward) */
    public static final Counter DELIVERY_BRANCH = Counter.build()
            .name("im_delivery_branch_total")
            .help("Delivery branch taken in routeAndDeliver.")
            .labelNames("branch")
            .register();

    /** 缓冲满/路由未就绪时回退直发计数（降级可见性） */
    public static final Counter MQ_INGRESS_DIRECT = Counter.build()
            .name("im_mq_ingress_direct_total")
            .help("Submits that escaped batching (buffer full / no route / disabled).")
            .register();

    // ============= gRPC 服务端指标 =============

    /** gRPC 服务端请求计数，label: method, result(success/error) */
    public static final Counter GRPC_SERVER_REQUESTS = Counter.build()
            .name("im_grpc_server_requests_total")
            .help("gRPC server requests.")
            .labelNames("method", "result")
            .register();

    /** gRPC 服务端耗时，label: method */
    public static final Histogram GRPC_SERVER_DURATION = Histogram.build()
            .name("im_grpc_server_duration_seconds")
            .help("gRPC server request duration.")
            .labelNames("method")
            .buckets(0.001, 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1)
            .register();

    // ============= 连接限制指标 =============

    /** 连接被拒绝计数，label: reason(ip_blocked/global_limit/ip_limit/rate_limit) */
    public static final Counter CONNECTION_REJECTED = Counter.build()
            .name("im_connection_rejected_total")
            .help("Connections rejected by limit handler.")
            .labelNames("reason")
            .register();

    // ============= 流量控制指标 =============

    /** 消息被流控丢弃计数，label: reason(throttled/oversized/frequency/bandwidth) */
    public static final Counter FLOW_CONTROL_DROPPED = Counter.build()
            .name("im_flowcontrol_dropped_total")
            .help("Messages dropped by flow control.")
            .labelNames("reason")
            .register();

    // ============= 连接生命周期指标 =============

    /** 断开连接计数，label: reason(normal/reconnect/heartbeat/error) */
    public static final Counter WS_DISCONNECTS = Counter.build()
            .name("im_ws_disconnects_total")
            .help("WebSocket disconnections by reason.")
            .labelNames("reason")
            .register();

    /** WebSocket 握手失败计数，label: reason(no_uid/bad_request/handshake_fail) */
    public static final Counter WS_HANDSHAKE_FAILURES = Counter.build()
            .name("im_ws_handshake_failures_total")
            .help("WebSocket handshake failures by reason.")
            .labelNames("reason")
            .register();

    // ============= 业务线程池指标 =============

    /** 线程池队列当前深度 */
    public static final Gauge THREADPOOL_QUEUE_SIZE = Gauge.build()
            .name("im_threadpool_queue_size")
            .help("Business threadpool queue depth.")
            .register();

    /** 线程池队列拒绝计数 */
    public static final Counter THREADPOOL_REJECTED = Counter.build()
            .name("im_threadpool_rejected_total")
            .help("Messages rejected due to threadpool queue full.")
            .register();

    // v18b：mq-callback / c2c-ack 池队列水位（ack 尾巴归因）
    public static final Gauge MQ_CALLBACK_QUEUE_SIZE = Gauge.build()
            .name("im_mq_callback_queue_size")
            .help("mqCallbackExecutor queue depth.")
            .register();

    public static final Gauge C2C_ACK_QUEUE_SIZE = Gauge.build()
            .name("im_c2c_ack_queue_size")
            .help("c2cAckExecutor queue depth.")
            .register();

    // ============= 便捷方法 =============

    /** 记录客户端消息分发成功 */
    public static Histogram.Timer startClientDispatch(String msgType) {
        return DISPATCH_DURATION.labels(msgType, "client").startTimer();
    }

    /** 记录 gRPC 转发消息分发成功 */
    public static Histogram.Timer startGrpcDispatch(String msgType) {
        return DISPATCH_DURATION.labels(msgType, "grpc").startTimer();
    }

    /** 记录 gRPC 服务端方法调用开始 */
    public static Histogram.Timer startGrpcServerCall(String method) {
        return GRPC_SERVER_DURATION.labels(method).startTimer();
    }
}
