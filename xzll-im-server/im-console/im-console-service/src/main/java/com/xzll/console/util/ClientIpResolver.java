package com.xzll.console.util;

import jakarta.servlet.http.HttpServletRequest;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

import java.util.Arrays;
import java.util.List;
import java.util.stream.Collectors;

/**
 * 客户端真实来源 IP 解析（可信代理边界）
 *
 * 拓扑：管理后台流量经 nginx（proxy_add_x_forwarded_for）转发到 im-console，
 * X-Forwarded-For 最右侧一条由 nginx 追加真实来源，左侧历史条目可由客户端伪造，
 * 因此取「第一项」会被伪造、审计 IP 不可信。
 *
 * 算法（从右往左跳过可信代理）：把链路视为 [XFF..., remoteAddr]，
 * 右起第一个不在可信代理集合内的地址即客户端真实 IP；整链可信时取最左一条。
 * 直连（remoteAddr 不在可信代理集合内）时忽略 XFF，直接取 remoteAddr。
 *
 * 默认只信任回环（nginx 与 im-console 同机部署的现网形态，开箱即用）。
 * RFC1918 私网段【不】默认信任：任何能直连 im-console 的私网主机都可伪造 XFF，
 * 默认信任整段私网等于放行审计 IP 改写。跨机 nginx 反代时，必须在 Nacos 的
 * imConsole-{profile}.yaml 配置 audit.trusted-proxies 为真实代理的精确 IP；
 * 仅当确有多实例且经过核实时，才允许配置最小必要 CIDR。
 *
 * @author xzll
 */
@Component
public class ClientIpResolver {

    /**
     * 默认可信代理：仅回环（同机 nginx 反代场景）。
     * 跨机代理须通过 audit.trusted-proxies 显式配置精确 IP，
     * 禁止默认信任 RFC1918 私网段。
     */
    public static final String DEFAULT_TRUSTED_PROXIES = "127.0.0.1,::1";

    private final List<String> trustedProxies;

    public ClientIpResolver(
            @Value("${audit.trusted-proxies:" + DEFAULT_TRUSTED_PROXIES + "}") String trustedProxiesCsv) {
        this.trustedProxies = Arrays.stream(trustedProxiesCsv.split(","))
                .map(String::trim)
                .filter(s -> !s.isEmpty())
                .collect(Collectors.toList());
    }

    /**
     * 从当前请求解析客户端真实 IP
     */
    public String resolve(HttpServletRequest request) {
        if (request == null) {
            return "unknown";
        }
        return resolve(request.getRemoteAddr(), request.getHeader("X-Forwarded-For"), trustedProxies);
    }

    /**
     * 纯函数：从 remoteAddr 与 X-Forwarded-For 解析客户端真实 IP（便于单测）
     */
    public static String resolve(String remoteAddr, String forwardedFor, List<String> trustedProxies) {
        String remote = normalizeIp(remoteAddr);
        if (remote.isEmpty()) {
            remote = "unknown";
        }
        if (forwardedFor == null || forwardedFor.isBlank()) {
            return remote;
        }
        // 从右往左：最右侧由可信代理追加，左侧可能是客户端伪造的历史条目
        String[] hops = forwardedFor.split(",");
        String current = remote;
        for (int i = hops.length - 1; i >= 0; i--) {
            String hop = normalizeIp(hops[i]);
            if (hop.isEmpty()) {
                break;
            }
            if (isTrusted(current, trustedProxies)) {
                current = hop;
            } else {
                break;
            }
        }
        return current;
    }

    /**
     * 地址是否落在可信代理集合内
     */
    static boolean isTrusted(String ip, List<String> trustedProxies) {
        for (String pattern : trustedProxies) {
            if (pattern.contains("/")) {
                if (ipv4InCidr(ip, pattern)) {
                    return true;
                }
            } else if (ip.equals(normalizeIp(pattern))) {
                return true;
            }
        }
        return false;
    }

    /**
     * IPv4 点分十进制 + 前缀长度匹配（只按字面解析，不触发 DNS）
     */
    static boolean ipv4InCidr(String ip, String cidr) {
        int slash = cidr.indexOf('/');
        if (slash <= 0) {
            return false;
        }
        long addr = parseIpv4(ip);
        long base = parseIpv4(cidr.substring(0, slash));
        if (addr < 0 || base < 0) {
            return false;
        }
        int prefix;
        try {
            prefix = Integer.parseInt(cidr.substring(slash + 1).trim());
        } catch (NumberFormatException e) {
            return false;
        }
        if (prefix < 0 || prefix > 32) {
            return false;
        }
        long mask = prefix == 0 ? 0 : (0xFFFFFFFFL << (32 - prefix)) & 0xFFFFFFFFL;
        return (addr & mask) == (base & mask);
    }

    static long parseIpv4(String ip) {
        if (ip == null) {
            return -1;
        }
        String[] parts = ip.split("\\.", -1);
        if (parts.length != 4) {
            return -1;
        }
        long value = 0;
        for (String part : parts) {
            if (part.isEmpty() || part.length() > 3) {
                return -1;
            }
            for (char c : part.toCharArray()) {
                if (c < '0' || c > '9') {
                    return -1;
                }
            }
            int octet = Integer.parseInt(part);
            if (octet > 255) {
                return -1;
            }
            value = (value << 8) | octet;
        }
        return value;
    }

    /**
     * 归一化：去空白、转小写、还原 IPv4-mapped IPv6、统一回环写法
     */
    static String normalizeIp(String raw) {
        if (raw == null) {
            return "";
        }
        String s = raw.trim().toLowerCase();
        if (s.startsWith("::ffff:") && s.indexOf('.') > 0) {
            s = s.substring(7);
        }
        if ("0:0:0:0:0:0:0:1".equals(s)) {
            s = "::1";
        }
        return s;
    }
}
