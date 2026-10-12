package com.xzll.connect.config;

import lombok.Getter;
import lombok.Setter;
import lombok.extern.slf4j.Slf4j;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.cloud.context.config.annotation.RefreshScope;

/**
 * ch08批C：单聊 ACK 前移开关（nacos 可热刷；compose env 重启生效为兜底方式）。
 *
 * earlyAckEnabled=false（默认）：现行为——business 落库后经 gRPC 回 ServerAckPush。
 * earlyAckEnabled=true：connect 在 MQ 可靠入队后立即回 server ACK，不等 business 落库；
 * 此时 business 侧（同名配置键）停发 ServerAckPush，避免双 ACK 责任混乱。
 * 混部窗口内双 ACK 由 SDK clientMsgId 幂等 + DB 单调状态守卫兜底（无害）。
 */
@Slf4j
@Setter
@Getter
@RefreshScope
@ConfigurationProperties(prefix = "im.connect.ack")
public class ImConnectAckConfig {

    /**
     * 单聊 server ACK 前移开关，默认关闭。
     */
    private boolean earlyAckEnabled = false;
}
