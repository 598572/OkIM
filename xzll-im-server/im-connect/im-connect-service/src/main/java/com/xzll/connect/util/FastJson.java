package com.xzll.connect.util;

import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.connect.service.dto.C2CMsgRetryEvent;

/**
 * ch08压力(2026-09-14)：热路径手写 JSON 构建——替代 hutool 反射式序列化。
 * Arthas 火焰图实测（r8k-d131-v4，8K 合流）：hutool JSONUtil.toJsonStr 在入口/重试登记
 * 每条消息 3 次反射序列化，字符串扩容 + 注解扫描合计 ~15% CPU（load 39/16 核主因之一）。
 * 输出与 hutool 同构（非空字段、同名属性），读取端 JSONUtil.toBean 零改动；
 * 往返等价由 C2CFastJsonRoundTripTest 锁定。
 */
public final class FastJson {

    private FastJson() {
    }

    /** C2CSendMsgAO → JSON（非空字段，属性名与 hutool bean 序列化一致） */
    public static String c2cSendMsgAo(C2CSendMsgAO dto) {
        StringBuilder sb = new StringBuilder(256 + (dto.getMsgContent() == null ? 0 : dto.getMsgContent().length()));
        sb.append('{');
        boolean first = true;
        first = str(sb, first, "msgId", dto.getMsgId());
        first = str(sb, first, "url", dto.getUrl());
        first = num(sb, first, "msgCreateTime", dto.getMsgCreateTime());
        first = str(sb, first, "chatId", dto.getChatId());
        first = str(sb, first, "replyToMsgId", dto.getReplyToMsgId());
        first = str(sb, first, "replyToContent", dto.getReplyToContent());
        first = str(sb, first, "replyToUserId", dto.getReplyToUserId());
        first = str(sb, first, "replyToNickname", dto.getReplyToNickname());
        first = str(sb, first, "clientMsgId", dto.getClientMsgId());
        first = str(sb, first, "fromUserId", dto.getFromUserId());
        first = str(sb, first, "toUserId", dto.getToUserId());
        first = num(sb, first, "msgFormat", dto.getMsgFormat());
        first = str(sb, first, "msgContent", dto.getMsgContent());
        first = str(sb, first, "firstUserName", dto.getFirstUserName());
        first = num(sb, first, "firstUserType", dto.getFirstUserType());
        first = str(sb, first, "secondUserName", dto.getSecondUserName());
        first = num(sb, first, "secondUserType", dto.getSecondUserType());
        first = num(sb, first, "retryMsgFlag", dto.getRetryMsgFlag());
        sb.append('}');
        return sb.toString();
    }

    /** ClusterEvent 包装层：{"clusterEventType":N,"data":"<转义后的 dto JSON>"} */
    public static String clusterEventWrap(int clusterEventType, String dataJson) {
        StringBuilder sb = new StringBuilder(dataJson.length() + 48);
        sb.append("{\"clusterEventType\":").append(clusterEventType).append(",\"data\":\"");
        escape(sb, dataJson);
        sb.append("\"}");
        return sb.toString();
    }

    /** C2CMsgRetryEvent → JSON（重试登记，非空字段） */
    public static String c2cRetryEvent(com.xzll.connect.service.dto.C2CMsgRetryEvent e) {
        StringBuilder sb = new StringBuilder(256 + (e.getMsgContent() == null ? 0 : e.getMsgContent().length()));
        sb.append('{');
        boolean first = true;
        first = str(sb, first, "clientMsgId", e.getClientMsgId());
        first = str(sb, first, "msgId", e.getMsgId());
        first = str(sb, first, "fromUserId", e.getFromUserId());
        first = str(sb, first, "toUserId", e.getToUserId());
        first = str(sb, first, "chatId", e.getChatId());
        first = num(sb, first, "retryCount", e.getRetryCount());
        first = str(sb, first, "msgContent", e.getMsgContent());
        first = num(sb, first, "msgFormat", e.getMsgFormat());
        first = num(sb, first, "msgCreateTime", e.getMsgCreateTime());
        first = str(sb, first, "createTime", e.getCreateTime());
        sb.append('}');
        return sb.toString();
    }

    /** 入口一步到位：C2CSendMsgAO → ClusterEvent 线上 JSON 的 UTF-8 字节（省中间 String） */
    public static byte[] ingressC2CSendEventBytes(int clusterEventType, C2CSendMsgAO dto) {
        StringBuilder sb = new StringBuilder(320 + (dto.getMsgContent() == null ? 0 : dto.getMsgContent().length()));
        sb.append("{\"clusterEventType\":").append(clusterEventType).append(",\"data\":\"");
        escape(sb, c2cSendMsgAo(dto));
        sb.append("\"}");
        // ASCII 安全段+中文段混合；String→UTF8 一次拷贝，无法避免
        return sb.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8);
    }

    private static boolean str(StringBuilder sb, boolean first, String name, String v) {
        if (v == null) {
            return first;
        }
        if (!first) {
            sb.append(',');
        }
        sb.append('"').append(name).append("\":\"");
        escape(sb, v);
        sb.append('"');
        return false;
    }

    private static boolean num(StringBuilder sb, boolean first, String name, Number v) {
        if (v == null) {
            return first;
        }
        if (!first) {
            sb.append(',');
        }
        sb.append('"').append(name).append("\":").append(v);
        return false;
    }

    /** 标准 JSON 字符串转义：仅处理必须项（", \, 控制符），中文原样输出 */
    private static void escape(StringBuilder sb, String s) {
        int n = s.length();
        for (int i = 0; i < n; i++) {
            char c = s.charAt(i);
            switch (c) {
                case '"':
                    sb.append("\\\"");
                    break;
                case '\\':
                    sb.append("\\\\");
                    break;
                case '\n':
                    sb.append("\\n");
                    break;
                case '\r':
                    sb.append("\\r");
                    break;
                case '\t':
                    sb.append("\\t");
                    break;
                case '\b':
                    sb.append("\\b");
                    break;
                case '\f':
                    sb.append("\\f");
                    break;
                default:
                    if (c < 0x20) {
                        sb.append(String.format("\\u%04x", (int) c));
                    } else {
                        sb.append(c);
                    }
            }
        }
    }
}
