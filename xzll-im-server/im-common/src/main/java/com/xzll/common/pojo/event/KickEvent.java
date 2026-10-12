package com.xzll.common.pojo.event;

import cn.hutool.core.util.StrUtil;
import cn.hutool.json.JSONUtil;
import lombok.AllArgsConstructor;
import lombok.Data;
import lombok.NoArgsConstructor;
import lombok.extern.slf4j.Slf4j;

/**
 * 踢线事件（Redis pub/sub 消息体，ch7 登出/踢线事件机制）
 * <p>
 * 发布方：im-auth（登出/批量登出）、im-console（管理员踢人）
 * 订阅方：im-connect（KickListener，关闭本实例上的用户连接）
 * <p>
 * 消息格式：{"userId":"123","deviceType":1,"reason":"logout"}
 * - userId：必填，被踢用户ID
 * - deviceType：ImTerminalType.code，null 表示全端
 * - reason：可选，触发原因（logout / batch_logout / console_kick / account_deleted）
 *
 * 注意：当前 im-connect 为单连接模型（addUserChannel 同用户新连接踢旧连接），
 * 消费者按 userId 关闭唯一连接，deviceType 仅作语义预留（多端模型落地后生效），
 * 单端登出当前等同全端踢。
 */
@Data
@NoArgsConstructor
@AllArgsConstructor
@Slf4j
public class KickEvent {

    private String userId;

    private Integer deviceType;

    private String reason;

    /**
     * 序列化为事件JSON
     */
    public static String toJson(String userId, Integer deviceType, String reason) {
        return JSONUtil.toJsonStr(new KickEvent(userId, deviceType, reason));
    }

    /**
     * 解析事件JSON；非法JSON或缺失 userId 返回 null
     */
    public static KickEvent fromJson(String json) {
        if (StrUtil.isBlank(json)) {
            return null;
        }
        try {
            KickEvent event = JSONUtil.toBean(json, KickEvent.class);
            return StrUtil.isBlank(event.getUserId()) ? null : event;
        } catch (Exception e) {
            log.warn("踢线事件JSON解析失败: {}", json, e);
            return null;
        }
    }
}
