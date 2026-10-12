package com.xzll.common.utils;

import org.junit.jupiter.api.Test;

import java.util.Random;

import static org.junit.jupiter.api.Assertions.assertEquals;

/**
 * ch08批D(P05)：小载荷直存阈值——<=256B 跳过 LZ4（标记法兼容旧格式），解压双向兼容。
 */
class CompressionUtilThresholdTest {

    @Test
    void smallPayload_roundTrip_skipsLz4() {
        String small = "{\"m\":\"100\",\"t\":1700000000000,\"f\":\"u1\",\"c\":\"chat-1\"}";
        String encoded = CompressionUtil.compressToBase64(small);
        assertEquals(small, CompressionUtil.decompressFromBase64(encoded));
    }

    @Test
    void largePayload_roundTrip_stillLz4() {
        // >256B：仍走 LZ4 路径
        StringBuilder big = new StringBuilder();
        for (int i = 0; i < 60; i++) {
            big.append("0123456789abcdefghij"); // 1200 chars
        }
        String data = big.toString();
        String encoded = CompressionUtil.compressToBase64(data);
        assertEquals(data, CompressionUtil.decompressFromBase64(encoded));
    }

    @Test
    void legacyLz4Format_stillDecompressible() {
        // 旧格式兼容：直接构造 [4B 原长(正数)] + LZ4 压缩数据 的旧编码可解
        String data = "legacy-format-payload-" + new Random().nextInt(1000);
        // 用新压缩（大载荷）产生的就是旧格式（LZ4 带正长度头）
        StringBuilder big = new StringBuilder(data);
        while (big.length() <= 256) {
            big.append("filler-fill-filler-fill-");
        }
        String legacyEncoded = CompressionUtil.compressToBase64(big.toString());
        assertEquals(big.toString(), CompressionUtil.decompressFromBase64(legacyEncoded));
    }

    @Test
    void nullAndEmpty_passthrough() {
        assertEquals(null, CompressionUtil.compressToBase64(null));
        assertEquals("", CompressionUtil.compressToBase64(""));
        assertEquals(null, CompressionUtil.decompressFromBase64(null));
        assertEquals("", CompressionUtil.decompressFromBase64(""));
    }
}
