package com.xzll.common.utils;

import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.Base64;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * CompressionUtil 新旧格式兼容测试（PP-147）。
 *
 * <p>背景：ch08 分支给 {@code compressToBase64} 增加了「小载荷直存」格式 —— 长度 int
 * 最高位置 1（负数）作标记、后随原文，用于跳过 LZ4。ch08 注释自称「双向兼容」，
 * 但实际是<b>单向</b>的：ch08 能读旧格式，而旧代码（第七章）读不了新格式，
 * 会解压失败并返回原始 base64 串。
 *
 * <p>后果（2026-09-18 实测）：把第七章代码部署到测试环境后，Redis 中由 ch08 写入的
 * 会话元数据无法解析，`JSONUtil.parseObj` 抛
 * 「A JSONObject text must begin with '{'」，导致 {@code lastChatList} 整体失败、
 * 客户端会话列表只能靠本地兜底渲染（单聊昵称头像空白）。
 *
 * <p>本测试钉住「旧代码必须能读新格式」这一兼容契约。
 */
class CompressionUtilCompatTest {

    /** 复刻 ch08 的「小载荷直存」编码：4 字节负数标记 + UTF-8 原文。 */
    private static String encodeSmallPayloadRaw(String text) {
        byte[] raw = text.getBytes(StandardCharsets.UTF_8);
        ByteBuffer buf = ByteBuffer.allocate(4 + raw.length);
        buf.putInt(raw.length | 0x80000000);   // 最高位置 1 = 未压缩标记
        buf.put(raw);
        return Base64.getEncoder().encodeToString(buf.array());
    }

    @Test
    @DisplayName("能解出 ch08「小载荷直存」格式的会话元数据 JSON")
    void decompressSmallPayloadFromCh08() {
        // 真实样本：一条会话元数据（<=256B，走直存分支）
        String metaJson = "{\"m\":\"2099856388429975554\",\"t\":1789479849110,"
                + "\"f\":\"146537663488\",\"c\":\"100-2-2092440079734804484\"}";
        String encoded = encodeSmallPayloadRaw(metaJson);

        String decoded = CompressionUtil.decompressFromBase64(encoded);

        assertEquals(metaJson, decoded,
                "ch08 直存格式必须能解回原文，否则上层 JSON 解析失败、lastChatList 整体不可用");
        assertTrue(decoded.startsWith("{"), "解出的内容必须是 JSON 对象文本");
    }

    @Test
    @DisplayName("旧格式（LZ4）仍能正常往返，不因新增兼容分支而回退")
    void legacyLz4RoundTripStillWorks() {
        String text = "{\"m\":\"1\",\"t\":123,\"f\":\"9\",\"c\":\"100-1-1-2\"}";
        String encoded = CompressionUtil.compressToBase64(text);

        assertEquals(text, CompressionUtil.decompressFromBase64(encoded),
                "既有 LZ4 路径不能被兼容分支破坏");
    }

    @Test
    @DisplayName("超过 256B 的载荷仍走 LZ4，往返正常")
    void largePayloadRoundTrip() {
        StringBuilder sb = new StringBuilder("{\"data\":\"");
        for (int i = 0; i < 400; i++) {
            sb.append('x');
        }
        sb.append("\"}");
        String text = sb.toString();
        assertTrue(text.getBytes(StandardCharsets.UTF_8).length > 256, "用例需大于直存阈值");

        String encoded = CompressionUtil.compressToBase64(text);
        assertEquals(text, CompressionUtil.decompressFromBase64(encoded));
    }

    @Test
    @DisplayName("非 Base64 / 损坏输入不抛异常，保持既有兜底语义")
    void brokenInputDoesNotThrow() {
        // 既有实现 catch 后返回原始串；新增分支不得改变该行为
        String broken = "!!!not-base64!!!";
        assertEquals(broken, CompressionUtil.decompressFromBase64(broken));
    }
}
