package com.xzll.connect.config;

import com.xzll.connect.grpc.MessageServiceGrpcImpl;
import io.grpc.Server;
import io.grpc.ServerBuilder;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import lombok.Data;

import jakarta.annotation.PostConstruct;
import jakarta.annotation.PreDestroy;
import jakarta.annotation.Resource;
import java.io.IOException;

/**
 * @Author: hzz
 * @Date: 2024/12/19
 * @Description: 优雅的gRPC配置类
 * 
 * 注意：Spring Boot 3.x 中，移除了 @Profile("!test") 和 @ConfigurationProperties
 * 以确保 gRPC 服务器在所有环境中都能正常启动
 */
@Slf4j
@Configuration
@Data
public class ElegantGrpcConfig {
    
    /**
     * 注入 Spring 管理的 MessageServiceGrpcImpl
     */
    @Resource
    private MessageServiceGrpcImpl messageServiceGrpcImpl;
    
    /**
     * gRPC服务器端口
     */
    @Value("${grpc.server.port:9091}")
    private int port;
    
    /**
     * 最大入站消息大小
     */
    @Value("${grpc.server.max-inbound-message-size:1048576}")
    private int maxInboundMessageSize;
    
    /**
     * 最大入站元数据大小
     */
    @Value("${grpc.server.max-inbound-metadata-size:8192}")
    private int maxInboundMetadataSize;
    
    /**
     * 保活时间（秒）
     */
    @Value("${grpc.server.keep-alive-time:30}")
    private int keepAliveTime;

    // SEC-18 F3: 跨节点中继共享密钥（metadata x-internal-key；与 GrpcClientConfig.internalKey 同一键）
    // 默认空=未配置，服务端拦截器 fail-closed 全拒并 WARN 提示——保 WS 主链路可用性的显式降级
    @Value("${grpc.client.internal-key:}")
    private String grpcInternalKey;
    
    /**
     * 保活超时时间（秒）
     */
    @Value("${grpc.server.keep-alive-timeout:5}")
    private int keepAliveTimeout;
    
    /**
     * 是否允许无调用时保活
     */
    @Value("${grpc.server.permit-keep-alive-without-calls:true}")
    private boolean permitKeepAliveWithoutCalls;
    
    private Server grpcServer;
    
    @PostConstruct
    public void startGrpcServer() {
        log.info("======== gRPC服务器启动开始 ========");
        log.info("gRPC配置: port={}, maxInboundMessageSize={}, keepAliveTime={}s", 
            port, maxInboundMessageSize, keepAliveTime);
        
        // 检查依赖注入
        if (messageServiceGrpcImpl == null) {
            log.error("gRPC服务启动失败: MessageServiceGrpcImpl 未注入（为null）");
            throw new IllegalStateException("MessageServiceGrpcImpl is null, gRPC server cannot start");
        }
        log.info("MessageServiceGrpcImpl 注入成功: {}", messageServiceGrpcImpl.getClass().getName());
        
        try {
            // ch08批D(P07)+万级 QPS 实测调整：显式有界业务线程池——gRPC ServerBuilder 默认
            // cached 线程池无界。2000 msg/s 实测 32 线程饱和（下行推送每条含写等待），
            // 扩到 128 线程/队列 5000（IO 密集；仍是显式有界，不再是无界 cached）。
            java.util.concurrent.ThreadPoolExecutor grpcServerExecutor = new java.util.concurrent.ThreadPoolExecutor(
                128, 128, 60L, java.util.concurrent.TimeUnit.SECONDS,
                new java.util.concurrent.LinkedBlockingQueue<>(5000),
                r -> {
                    Thread t = new Thread(r, "grpc-server-biz");
                    t.setDaemon(true);
                    return t;
                },
                new java.util.concurrent.ThreadPoolExecutor.AbortPolicy());
            grpcServerExecutor.allowCoreThreadTimeOut(true);

            grpcServer = ServerBuilder.forPort(port)
                    .addService(messageServiceGrpcImpl)
                    // SEC-18 F3: 共享密钥拦截——密钥未配置/缺失/不匹配一律 UNAUTHENTICATED（fail-closed）
                    .intercept(new InternalAuthServerInterceptor(() -> grpcInternalKey))
                    .executor(grpcServerExecutor)
                    .maxInboundMessageSize(maxInboundMessageSize)
                    .maxInboundMetadataSize(maxInboundMetadataSize)
                    .keepAliveTime(keepAliveTime, java.util.concurrent.TimeUnit.SECONDS)
                    .keepAliveTimeout(keepAliveTimeout, java.util.concurrent.TimeUnit.SECONDS)
                    .permitKeepAliveWithoutCalls(permitKeepAliveWithoutCalls)
                    .build()
                    .start();
            
            log.info("======== gRPC服务器启动成功 监听端口: {} ========", port);
            
            // 添加关闭钩子
            Runtime.getRuntime().addShutdownHook(new Thread(() -> {
                log.info("正在关闭gRPC服务器...");
                stopGrpcServer();
                log.info("gRPC服务器已关闭");
            }));
        } catch (IOException e) {
            log.error("gRPC服务器启动失败: port={}, error={}", port, e.getMessage(), e);
            throw new RuntimeException("gRPC服务器启动失败", e);
        }
    }
    
    @PreDestroy
    public void stopGrpcServer() {
        if (grpcServer != null) {
            grpcServer.shutdown();
            try {
                if (!grpcServer.awaitTermination(30, java.util.concurrent.TimeUnit.SECONDS)) {
                    grpcServer.shutdownNow();
                    if (!grpcServer.awaitTermination(5, java.util.concurrent.TimeUnit.SECONDS)) {
                        log.error("gRPC服务器无法正常关闭");
                    }
                }
            } catch (InterruptedException e) {
                grpcServer.shutdownNow();
                Thread.currentThread().interrupt();
            }
        }
    }
    
    @Bean
    public Server grpcServer() {
        return grpcServer;
    }
} 