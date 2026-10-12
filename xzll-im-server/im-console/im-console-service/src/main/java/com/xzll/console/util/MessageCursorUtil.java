package com.xzll.console.util;

import cn.hutool.core.util.StrUtil;

/**
 * 消息游标分页工具类（纯函数，无外部依赖）
 *
 * 游标格式: "{msgCreateTime}_{msgId}"
 * - msgCreateTime: 消息创建时间（毫秒时间戳，Long）
 * - msgId: 消息唯一ID（雪花 String）
 *
 * 排序约定: (msgCreateTime DESC, msgId DESC) 双字段，保证同毫秒内排序稳定
 *
 * @author xzll
 */
public final class MessageCursorUtil {

    private static final String SEPARATOR = "_";

    private MessageCursorUtil() {
    }

    /**
     * 编码游标
     *
     * @param msgCreateTime 消息创建时间（毫秒时间戳）
     * @param msgId         消息唯一ID
     * @return 游标字符串；参数非法时返回 null（调用方按第一页处理）
     */
    public static String encodeCursor(Long msgCreateTime, String msgId) {
        if (msgCreateTime == null || StrUtil.isBlank(msgId)) {
            return null;
        }
        return msgCreateTime + SEPARATOR + msgId;
    }

    /**
     * 解码游标
     *
     * @param cursor 游标字符串，如 "1787973176374_2093533130978066450"
     * @return 游标对象；入参为空或格式非法时返回 null（调用方按第一页处理）
     */
    public static Cursor decodeCursor(String cursor) {
        if (StrUtil.isBlank(cursor)) {
            return null;
        }
        int idx = cursor.indexOf(SEPARATOR);
        if (idx <= 0 || idx == cursor.length() - 1) {
            return null;
        }
        long msgCreateTime;
        try {
            msgCreateTime = Long.parseLong(cursor.substring(0, idx));
        } catch (NumberFormatException e) {
            return null;
        }
        String msgId = cursor.substring(idx + 1);
        if (StrUtil.isBlank(msgId)) {
            return null;
        }
        return new Cursor(msgCreateTime, msgId);
    }

    /**
     * hasMore 判定：取 limit+1 条，存在第 limit+1 条说明还有下一页
     *
     * @param fetchedSize 实际取到的条数（可能为 limit+1）
     * @param limit       每页条数
     * @return true-还有下一页
     */
    public static boolean hasMore(int fetchedSize, int limit) {
        return fetchedSize > limit;
    }

    /**
     * 游标解码结果
     */
    public static class Cursor {
        private final long msgCreateTime;
        private final String msgId;

        public Cursor(long msgCreateTime, String msgId) {
            this.msgCreateTime = msgCreateTime;
            this.msgId = msgId;
        }

        public long getMsgCreateTime() {
            return msgCreateTime;
        }

        public String getMsgId() {
            return msgId;
        }

        @Override
        public String toString() {
            return "Cursor{" + msgCreateTime + SEPARATOR + msgId + '}';
        }
    }
}
