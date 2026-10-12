package com.xzll.common.config;

import lombok.Data;
import org.springframework.boot.context.properties.ConfigurationProperties;

/**
 * @Author: hzz
 * @Date: 2024/12/19
 * @Description: gRPC客户端配置
 */
@Data
@ConfigurationProperties(prefix = "grpc.client")
public class GrpcClientConfig {
    
    /**
     * gRPC服务器默认端口
     */
    private int defaultPort = 9091;
    
    /**
     * 连接超时时间（秒）
     */
    private int connectTimeout = 10;
    
    /**
     * 保活时间（秒）
     */
    private int keepAliveTime = 30;
    
    /**
     * 保活超时时间（秒）
     */
    private int keepAliveTimeout = 5;
    
    /**
     * 最大入站消息大小
     * ch08批A(P06)：默认值对齐此前 SmartGrpcClientManager 硬编码的 10MB（保持行为不变，改由配置承载）
     */
    private int maxInboundMessageSize = 10 * 1024 * 1024; // 10MB

    /**
     * 最大入站元数据大小
     * ch08批A(P06)：对齐此前硬编码 8KB
     */
    private int maxInboundMetadataSize = 8192; // 8KB

    /**
     * 是否允许无调用时保活
     */
    private boolean permitKeepAliveWithoutCalls = true;

    /**
     * SEC-18 F3: 跨节点中继共享密钥（metadata x-internal-key）。
     * 客户端侧经 GrpcInternalAuth.clientInterceptor 注入；服务端侧（im-connect
     * InternalAuthServerInterceptor）空值即 fail-closed 全拒。默认空=未配置（裸奔不可用）。
     */
    private String internalKey = "";
} 