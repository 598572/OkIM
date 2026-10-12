package com.xzll.console.util;

import org.junit.jupiter.api.Test;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;

/**
 * ClientIpResolver 纯函数单测：可信代理边界 + 伪造头防护
 *
 * 默认边界只信任回环；私网直连必须忽略伪造 XFF（默认不信任 RFC1918）。
 * 显式配置（audit.trusted-proxies）后才认领对应代理地址。
 */
class ClientIpResolverTest {

    /**
     * 显式配置的可信代理集合示例（生产中只应配置真实代理的精确 IP，
     * 多实例且核实后才允许最小 CIDR）
     */
    private static final List<String> EXPLICITLY_TRUSTED = List.of(
            "127.0.0.1", "::1", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16");

    @Test
    void defaultTrustIsLoopbackOnly_neverRfc1918() {
        // 默认值回归钉子：只允许回环，禁止恢复私网段默认信任
        assertEquals("127.0.0.1,::1", ClientIpResolver.DEFAULT_TRUSTED_PROXIES);
    }

    @Test
    void defaultConfig_privateDirectPeerIgnoresForgedForwardedHeader() {
        // 未显式配置时，来自私网地址的直连请求忽略伪造的 XFF：
        // 默认不信任 RFC1918，私网主机不能借 XFF 改写审计来源 IP
        List<String> defaults = List.of("127.0.0.1", "::1");

        assertEquals("192.168.1.50",
                ClientIpResolver.resolve("192.168.1.50", "1.2.3.4", defaults));
        assertEquals("10.1.2.3",
                ClientIpResolver.resolve("10.1.2.3", "8.8.8.8, 1.2.3.4", defaults));
        assertEquals("172.18.0.5",
                ClientIpResolver.resolve("172.18.0.5", "1.2.3.4, 198.51.100.7", defaults));
    }

    @Test
    void defaultConfig_loopbackProxyStillYieldsRealClient() {
        // 同机 nginx（现网形态）默认即可用：nginx 追加的真实来源在 XFF 最右，可被提取
        List<String> defaults = List.of("127.0.0.1", "::1");

        assertEquals("203.0.113.9",
                ClientIpResolver.resolve("127.0.0.1", "1.2.3.4, 203.0.113.9", defaults));
    }

    @Test
    void explicitTrust_takesRealClientFromProxyAddChain() {
        // 显式配置真实代理（含经核实的 CIDR）后，
        // 仍能从 proxy_add_x_forwarded_for 形成的链路取到真实来源
        assertEquals("198.51.100.7",
                ClientIpResolver.resolve("172.18.0.5", "1.2.3.4, 198.51.100.7", EXPLICITLY_TRUSTED));
        assertEquals("198.51.100.7",
                ClientIpResolver.resolve("192.168.1.101", "198.51.100.7, 10.2.3.4", EXPLICITLY_TRUSTED));
    }

    @Test
    void directUntrustedPeerIgnoresForwardedHeader() {
        // 直连后端（非可信代理）+ 伪造 XFF：取 remoteAddr
        assertEquals("203.0.113.9",
                ClientIpResolver.resolve("203.0.113.9", "1.2.3.4", EXPLICITLY_TRUSTED));
    }

    @Test
    void noForwardedHeaderReturnsRemoteAddr() {
        assertEquals("172.18.0.5", ClientIpResolver.resolve("172.18.0.5", null, EXPLICITLY_TRUSTED));
        assertEquals("172.18.0.5", ClientIpResolver.resolve("172.18.0.5", "  ", EXPLICITLY_TRUSTED));
    }

    @Test
    void allTrustedChainFallsBackToLeftmost() {
        // 全链可信时取最左（无法进一步区分）
        assertEquals("10.2.3.4",
                ClientIpResolver.resolve("10.1.2.3", "10.2.3.4, 10.9.9.9", EXPLICITLY_TRUSTED));
    }

    @Test
    void garbageForwardedEntriesDoNotCrashAndDoNotWin() {
        // 垃圾条目出现在真实来源左侧：循环停在第一个非可信项（真实来源）
        assertEquals("198.51.100.7",
                ClientIpResolver.resolve("172.18.0.5", "not-an-ip, ,, 198.51.100.7", EXPLICITLY_TRUSTED));
    }

    @Test
    void ipv4MappedIpv6AndLoopbackAreNormalized() {
        assertEquals("203.0.113.9",
                ClientIpResolver.resolve("::ffff:172.18.0.5", "203.0.113.9", EXPLICITLY_TRUSTED));
        assertEquals("::1", ClientIpResolver.normalizeIp("0:0:0:0:0:0:0:1"));
    }

    @Test
    void cidrBoundaryIsRespected() {
        // 仅当显式配置了 CIDR 才按其边界认领；未覆盖的相邻段按直连处理
        List<String> custom = List.of("172.20.0.0/16");
        assertEquals("172.20.0.9",
                ClientIpResolver.resolve("172.20.0.1", "172.20.0.9", custom));
        // 172.21.x 不在自定义 CIDR 内：作为非可信来源直连，XFF 被忽略
        assertEquals("172.21.0.9",
                ClientIpResolver.resolve("172.21.0.9", "8.8.8.8", custom));
    }

    @Test
    void blankRemoteAddrYieldsUnknown() {
        assertEquals("unknown", ClientIpResolver.resolve(null, "1.2.3.4", EXPLICITLY_TRUSTED));
        assertEquals("unknown", ClientIpResolver.resolve("", null, EXPLICITLY_TRUSTED));
    }
}
