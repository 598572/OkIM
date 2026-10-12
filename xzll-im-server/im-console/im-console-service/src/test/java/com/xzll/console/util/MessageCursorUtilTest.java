package com.xzll.console.util;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * 消息游标纯函数单测（CH7W-075）：
 * 1. encodeCursor/decodeCursor 往返一致
 * 2. 异常输入兜底（空串/缺分隔符/时间戳非法 → null）
 * 3. hasMore 判定 limit+1 边界（恰好整页/超一页/少一页）
 */
class MessageCursorUtilTest {

    // ==================== encodeCursor ====================

    @Test
    void encodeCursor_normal_returnsTimeUnderscoreMsgId() {
        assertEquals("1787973176374_2093533130978066450",
                MessageCursorUtil.encodeCursor(1787973176374L, "2093533130978066450"));
    }

    @Test
    void encodeCursor_nullOrBlankInput_returnsNull() {
        assertNull(MessageCursorUtil.encodeCursor(null, "2093533130978066450"));
        assertNull(MessageCursorUtil.encodeCursor(1787973176374L, null));
        assertNull(MessageCursorUtil.encodeCursor(1787973176374L, ""));
        assertNull(MessageCursorUtil.encodeCursor(1787973176374L, "  "));
    }

    // ==================== decodeCursor ====================

    @Test
    void decodeCursor_roundTrip_returnsSameTimeAndMsgId() {
        MessageCursorUtil.Cursor cursor = MessageCursorUtil.decodeCursor("1787973176374_2093533130978066450");
        assertEquals(1787973176374L, cursor.getMsgCreateTime());
        assertEquals("2093533130978066450", cursor.getMsgId());
    }

    @Test
    void decodeCursor_encodeDecodeRoundTrip_consistent() {
        String cursorStr = MessageCursorUtil.encodeCursor(1787973176374L, "2093533130978066450");
        MessageCursorUtil.Cursor cursor = MessageCursorUtil.decodeCursor(cursorStr);
        assertEquals(1787973176374L, cursor.getMsgCreateTime());
        assertEquals("2093533130978066450", cursor.getMsgId());
    }

    @Test
    void decodeCursor_msgIdContainsUnderscore_splitAtFirstSeparator() {
        MessageCursorUtil.Cursor cursor = MessageCursorUtil.decodeCursor("123_456_789");
        assertEquals(123L, cursor.getMsgCreateTime());
        assertEquals("456_789", cursor.getMsgId());
    }

    @Test
    void decodeCursor_blankOrNull_returnsNull() {
        assertNull(MessageCursorUtil.decodeCursor(null));
        assertNull(MessageCursorUtil.decodeCursor(""));
        assertNull(MessageCursorUtil.decodeCursor("   "));
    }

    @Test
    void decodeCursor_malformed_returnsNull() {
        // 缺分隔符
        assertNull(MessageCursorUtil.decodeCursor("1787973176374"));
        // 分隔符在开头（时间戳缺失）
        assertNull(MessageCursorUtil.decodeCursor("_2093533130978066450"));
        // 分隔符在结尾（msgId 缺失）
        assertNull(MessageCursorUtil.decodeCursor("1787973176374_"));
        // 时间戳非法
        assertNull(MessageCursorUtil.decodeCursor("abc_2093533130978066450"));
        assertNull(MessageCursorUtil.decodeCursor("12a_2093533130978066450"));
        // 时间戳超长溢出
        assertNull(MessageCursorUtil.decodeCursor("99999999999999999999999_2093533130978066450"));
    }

    // ==================== hasMore（limit+1 判定） ====================

    @Test
    void hasMore_overOnePage_true() {
        // 超一页：取到 limit+1 条 → 还有下一页
        assertTrue(MessageCursorUtil.hasMore(21, 20));
        assertTrue(MessageCursorUtil.hasMore(2, 1));
    }

    @Test
    void hasMore_exactFullPage_false() {
        // 恰好整页：只有 limit 条（limit+1 取不到第 limit+1 条）→ 无下一页
        // 这正是修复点：旧实现 hasMore=size==limit 在恰好整页时误判为 true
        assertFalse(MessageCursorUtil.hasMore(20, 20));
        assertFalse(MessageCursorUtil.hasMore(1, 1));
    }

    @Test
    void hasMore_lessThanOnePage_false() {
        // 少一页
        assertFalse(MessageCursorUtil.hasMore(0, 20));
        assertFalse(MessageCursorUtil.hasMore(19, 20));
        assertFalse(MessageCursorUtil.hasMore(5, 20));
    }
}
