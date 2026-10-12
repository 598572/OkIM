package com.xzll.connect.config;

import com.codahale.metrics.jvm.GarbageCollectorMetricSet;
import com.codahale.metrics.jvm.MemoryUsageGaugeSet;
import com.codahale.metrics.jvm.ThreadStatesGaugeSet;
import com.sun.management.OperatingSystemMXBean;
import io.netty.buffer.PooledByteBufAllocator;
import io.prometheus.client.hotspot.DefaultExports;
import lombok.extern.slf4j.Slf4j;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;


import com.codahale.metrics.MetricRegistry;
import io.prometheus.client.CollectorRegistry;
import io.prometheus.client.dropwizard.DropwizardExports;
import io.prometheus.client.exporter.HTTPServer;

import java.io.IOException;
import java.lang.management.ManagementFactory;


import com.xzll.connect.netty.channel.LocalChannelManager;

import jakarta.annotation.Resource;


/**
 * @Author: hzz
 * @Date: 2024/7/3 22:47:05
 * @Description: Prometheus 指标配置
 */
@Configuration
@Slf4j
public class MetricsConfig {
    @Resource
    private IMConnectServerConfig imConnectServerConfig;

    // ch08批A(A3)：启动期耦合说明——本 bean 依赖 WsBusinessExecutorConfig#wsBusinessExecutor（@Primary）。
    // 若该 bean 被移除/条件化，此处启动将失败；移除时需同步删除下方 registerWsBusinessExecutorMetrics 调用。
    @Bean
    public MetricRegistry metricRegistry(
            org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor wsBusinessExecutor) {

        MetricRegistry metricRegistry = new MetricRegistry();

        // 注册 JVM 内存使用情况指标
        metricRegistry.register("jvm.memory", new MemoryUsageGaugeSet());
        // 注册 JVM 线程指标
        metricRegistry.register("jvm.threads", new ThreadStatesGaugeSet());
        // 注册 JVM GC 指标
        metricRegistry.register("jvm.gc", new GarbageCollectorMetricSet());

        // 注册系统 CPU 和内存指标
        OperatingSystemMXBean osBean = ManagementFactory.getPlatformMXBean(OperatingSystemMXBean.class);
        metricRegistry.register("system.cpu.load", (com.codahale.metrics.Gauge<Double>) osBean::getSystemCpuLoad);
        metricRegistry.register("system.memory.total", (com.codahale.metrics.Gauge<Long>) osBean::getTotalPhysicalMemorySize);
        metricRegistry.register("system.memory.free", (com.codahale.metrics.Gauge<Long>) osBean::getFreePhysicalMemorySize);

        // 注册连接数指标
        registerConnectionMetrics();

        // ch08批A(A3)：WS 业务线程池水位指标
        registerWsBusinessExecutorMetrics(wsBusinessExecutor);

        // 注册 Netty ByteBuf 内存池指标
        registerNettyBufferMetrics();

        return metricRegistry;
    }

    @Bean
    public HTTPServer prometheusHttpServer(MetricRegistry metricRegistry) throws IOException {
        CollectorRegistry.defaultRegistry.register(new DropwizardExports(metricRegistry));
        // 启动 Prometheus HTTP Server，端口号为 10000
        HTTPServer httpServer = null;
        // 注册 JVM 和线程等指标
        DefaultExports.initialize();
        try {
            // 启动 HTTP 服务器来暴露指标
            httpServer = new HTTPServer(imConnectServerConfig.getPrometheusPort());
            log.info("Prometheus HTTP Server 启动成功，端口: {}", imConnectServerConfig.getPrometheusPort());
        } catch (Exception e) {
            log.error("prometheus采集服务器创建失败e:", e);
        }
        return httpServer;
    }

    /**
     * 注册连接数相关指标（读取 LocalChannelManager 的 AtomicInteger）
     */
    private void registerConnectionMetrics() {
        io.prometheus.client.Gauge activeGauge = io.prometheus.client.Gauge.build()
                .name("netty_connections_active")
                .help("Current active WebSocket connections.")
                .create()
                .setChild(new io.prometheus.client.Gauge.Child() {
                    @Override
                    public double get() {
                        return LocalChannelManager.getActiveConnectionCount();
                    }
                })
                .register();

        io.prometheus.client.Gauge totalGauge = io.prometheus.client.Gauge.build()
                .name("netty_connections_total")
                .help("Total historical WebSocket connections.")
                .create()
                .setChild(new io.prometheus.client.Gauge.Child() {
                    @Override
                    public double get() {
                        return LocalChannelManager.getTotalConnectionCount();
                    }
                })
                .register();

        io.prometheus.client.Gauge onlineUsers = io.prometheus.client.Gauge.build()
                .name("netty_online_users")
                .help("Current online user count.")
                .create()
                .setChild(new io.prometheus.client.Gauge.Child() {
                    @Override
                    public double get() {
                        return LocalChannelManager.getAllOnLineUserId().size();
                    }
                })
                .register();

        log.info("连接数指标注册完成");
    }

    /**
     * 注册 Netty PooledByteBufAllocator 内存池指标
     * 压测时监控内存池使用情况，防止 OOM
     */
    private void registerNettyBufferMetrics() {
        PooledByteBufAllocator allocator = PooledByteBufAllocator.DEFAULT;

        // 堆内存使用量（字节）
        io.prometheus.client.Gauge.build()
                .name("netty_buffer_heap_used_bytes")
                .help("PooledByteBufAllocator heap memory used in bytes.")
                .create()
                .setChild(new io.prometheus.client.Gauge.Child() {
                    @Override
                    public double get() {
                        return allocator.metric().usedHeapMemory();
                    }
                })
                .register();

        // 直接内存使用量（字节）
        io.prometheus.client.Gauge.build()
                .name("netty_buffer_direct_used_bytes")
                .help("PooledByteBufAllocator direct memory used in bytes.")
                .create()
                .setChild(new io.prometheus.client.Gauge.Child() {
                    @Override
                    public double get() {
                        return allocator.metric().usedDirectMemory();
                    }
                })
                .register();

        // 堆 Arena 数量
        io.prometheus.client.Gauge.build()
                .name("netty_buffer_heap_arenas")
                .help("Number of heap arenas.")
                .create()
                .setChild(new io.prometheus.client.Gauge.Child() {
                    @Override
                    public double get() {
                        return allocator.metric().numHeapArenas();
                    }
                })
                .register();

        // 直接 Arena 数量
        io.prometheus.client.Gauge.build()
                .name("netty_buffer_direct_arenas")
                .help("Number of direct arenas.")
                .create()
                .setChild(new io.prometheus.client.Gauge.Child() {
                    @Override
                    public double get() {
                        return allocator.metric().numDirectArenas();
                    }
                })
                .register();

        // Normal 级别 buffer 分配数
        io.prometheus.client.Gauge.build()
                .name("netty_buffer_normal_allocations")
                .help("Total normal buffer allocations from pool.")
                .create()
                .setChild(new io.prometheus.client.Gauge.Child() {
                    @Override
                    public double get() {
                        long total = 0;
                        for (int i = 0; i < allocator.metric().numHeapArenas(); i++) {
                            total += allocator.metric().heapArenas().get(i).numNormalAllocations();
                        }
                        return total;
                    }
                })
                .register();

        log.info("Netty ByteBuf 内存池指标注册完成");
    }

    /**
     * ch08批A(A3)：注册 WS 业务线程池水位指标（队列深度/活跃线程/当前池大小），
     * 用于压测期观察 ws-biz 池是否接近 2000 队列上限（池饱和 Abort 拒绝/服务忙响应的前兆）。
     */
    private void registerWsBusinessExecutorMetrics(org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor executor) {
        java.util.concurrent.ThreadPoolExecutor pool = executor.getThreadPoolExecutor();

        io.prometheus.client.Gauge.build()
                .name("ws_biz_executor_queue_size")
                .help("WS business executor queued tasks.")
                .create()
                .setChild(new io.prometheus.client.Gauge.Child() {
                    @Override
                    public double get() {
                        return pool.getQueue().size();
                    }
                })
                .register();

        io.prometheus.client.Gauge.build()
                .name("ws_biz_executor_active_threads")
                .help("WS business executor active threads.")
                .create()
                .setChild(new io.prometheus.client.Gauge.Child() {
                    @Override
                    public double get() {
                        return pool.getActiveCount();
                    }
                })
                .register();

        io.prometheus.client.Gauge.build()
                .name("ws_biz_executor_pool_size")
                .help("WS business executor current pool size.")
                .create()
                .setChild(new io.prometheus.client.Gauge.Child() {
                    @Override
                    public double get() {
                        return pool.getPoolSize();
                    }
                })
                .register();

        log.info("WS业务线程池指标注册完成");
    }
}
