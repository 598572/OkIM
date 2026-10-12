package com.xzll.business.handler.group;

import com.xzll.business.service.ChatListService;
import com.xzll.business.service.MobPushService;
import com.xzll.business.service.NotificationSettingsService;
import com.xzll.business.service.impl.ServerAckSimpleRetryService;
import com.xzll.common.constant.MsgStatusEnum;
import com.xzll.common.pojo.request.GroupOffLineMsgAO;
import com.xzll.common.util.ProtoConverterUtil;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

import jakarta.annotation.Resource;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * @Author: hzz
 * @Date: 2026-04-14
 * @Description: 群离线消息处理器
 *
 * 完整流程：
 * 1. 更新MongoDB消息状态为离线
 * 2. 更新Redis会话列表元数据（接收方）
 * 3. 构建推送内容并通过MobPush推送给离线成员
 * 4. 发送服务端ACK给发送方
 */
@Slf4j
@Component
public class GroupOffLineMsgHandler {

    /** 异步推送线程池，避免MobPush HTTP调用阻塞MQ消费线程 */
    private static final ExecutorService PUSH_EXECUTOR = Executors.newFixedThreadPool(2,
        r -> { Thread t = new Thread(r, "offline-push-async"); t.setDaemon(true); return t; });

    @Resource
    private ChatListService chatListService;

    @Resource
    private MobPushService mobPushService;

    @Resource
    private NotificationSettingsService notificationSettingsService;

    @Resource
    private ServerAckSimpleRetryService serverAckSimpleRetryService;

    /**
     * 群离线消息处理
     *
     * @param dto 群离线消息AO（包含目标离线用户toUserId）
     */
    public void handleGroupOffLineMsg(GroupOffLineMsgAO dto) {
        log.debug("【GroupOffLineMsgHandler开始】处理群离线消息 - msgId:{}, groupId:{}, from:{}, to:{}, status:{}",
            dto.getMsgId(), dto.getGroupId(), dto.getFromUserId(), dto.getToUserId(), dto.getMsgStatus());

        // 1. 更新Redis会话列表元数据（接收方）
        try {
            chatListService.updateChatListMetadata(
                dto.getToUserId(),   // 接收方（离线成员）
                dto.getChatId(),
                dto.getMsgId(),
                dto.getFromUserId(),
                dto.getMsgCreateTime()
            );
            log.debug("【GroupOffLineMsgHandler-会话列表更新】更新接收方会话列表元数据成功 - toUserId:{}, chatId:{}, msgId:{}",
                dto.getToUserId(), dto.getChatId(), dto.getMsgId());
        } catch (Exception e) {
            log.error("【GroupOffLineMsgHandler-会话列表失败】更新接收方会话列表元数据失败 - toUserId:{}, chatId:{}, msgId:{}",
                dto.getToUserId(), dto.getChatId(), dto.getMsgId(), e);
        }

        // 2. 【优化】通过MobPush异步推送离线消息通知（不阻塞主流程）
        if (mobPushService.isEnabled() && notificationSettingsService.isPushAllowed(dto.getToUserId(), "group")) {
            CompletableFuture.runAsync(() -> {
                try {
                    Map<String, String> extras = new HashMap<>();
                    extras.put("type", "group_message");
                    extras.put("msgId", dto.getMsgId());
                    extras.put("groupId", dto.getGroupId());
                    extras.put("fromUserId", dto.getFromUserId());
                    extras.put("chatId", dto.getChatId());

                    String pushContent = buildPushContent(dto.getMsgFormat(), dto.getMsgContent());
                    mobPushService.pushToAlias(
                        dto.getToUserId(),
                        "群消息",
                        pushContent,
                        extras
                    );
                    log.debug("【GroupOffLineMsgHandler-MobPush】离线推送已发送 - toUserId:{}, msgId:{}, groupId:{}",
                        dto.getToUserId(), dto.getMsgId(), dto.getGroupId());
                } catch (Exception e) {
                    log.error("【GroupOffLineMsgHandler-MobPush】离线推送失败(不影响主流程) - toUserId:{}, msgId:{}, groupId:{}",
                        dto.getToUserId(), dto.getMsgId(), dto.getGroupId(), e);
                }
            }, PUSH_EXECUTOR);
        }

        // 3. 发送服务端ACK
        try {
            com.xzll.grpc.ServerAckPush ackPush = com.xzll.grpc.ServerAckPush.newBuilder()
                    .setClientMsgId(ProtoConverterUtil.uuidStringToBytes(dto.getClientMsgId()))
                    .setMsgId(ProtoConverterUtil.snowflakeStringToLong(dto.getMsgId()))
                    .setToUserId(ProtoConverterUtil.snowflakeStringToLong(dto.getFromUserId()))
                    .setMsgReceivedStatus(MsgStatusEnum.MsgStatus.SERVER_RECEIVED.getCode())
                    .setReceiveTime(System.currentTimeMillis())
                    .build();

            log.debug("【GroupOffLineMsgHandler-ACK构建完成】ServerAckPush构建完成 - clientMsgId:{}, msgId:{}, toUserId:{}",
                ProtoConverterUtil.bytesToUuidString(ackPush.getClientMsgId()), ackPush.getMsgId(), ackPush.getToUserId());

            CompletableFuture<Boolean> future = serverAckSimpleRetryService.sendServerAckWithRetry(ackPush);
            future.whenComplete((success, throwable) -> {
                if (throwable != null) {
                    log.error("【GroupOffLineMsgHandler-ACK重试异常】群离线消息服务端ACK(MQ重试)异常 - clientMsgId:{}, msgId:{}, error:{}",
                        dto.getClientMsgId(), dto.getMsgId(), throwable.getMessage(), throwable);
                } else if (success) {
                    log.info("【GroupOffLineMsgHandler-ACK发送成功】群离线消息服务端ACK发送成功 - clientMsgId:{}, msgId:{}, from:{}, to:{}",
                        dto.getClientMsgId(), dto.getMsgId(), dto.getFromUserId(), dto.getToUserId());
                } else {
                    log.error("【GroupOffLineMsgHandler-ACK最终失败】群离线消息服务端ACK(MQ重试)最终失败 - clientMsgId:{}, msgId:{}, from:{}, to:{}",
                        dto.getClientMsgId(), dto.getMsgId(), dto.getFromUserId(), dto.getToUserId());
                }
            });
        } catch (Exception e) {
            log.error("【GroupOffLineMsgHandler-ACK异常】群离线消息服务端ACK异常 - clientMsgId:{}, msgId:{}",
                dto.getClientMsgId(), dto.getMsgId(), e);
        }

        log.info("【GroupOffLineMsgHandler完成】群离线消息处理完成 - msgId:{}, toUserId:{}, groupId:{}",
            dto.getMsgId(), dto.getToUserId(), dto.getGroupId());
    }

    /**
     * 构建推送内容预览（按消息类型返回友好描述）
     * format: 1=文本 2=语音 3=位置 4=图片 5=视频 6=文件 7=表情 8=链接 9=系统 10=撤回
     */
    private String buildPushContent(Integer msgFormat, String content) {
        int format = msgFormat != null ? msgFormat : 1;
        switch (format) {
            case 1:  // TEXT
                if (content == null || content.isEmpty()) return "您有一条新群消息";
                return content.length() > 50 ? content.substring(0, 50) + "..." : content;
            case 2:  return "[语音消息]";
            case 3:  return "[位置消息]";
            case 4:  return "[图片]";
            case 5:  return "[视频]";
            case 6:  return "[文件]";
            case 7:  return "[表情]";
            case 8:  // LINK
                if (content != null && !content.isEmpty()) {
                    try {
                        cn.hutool.json.JSONObject json = cn.hutool.json.JSONUtil.parseObj(content);
                        String title = json.getStr("title");
                        if (title != null && !title.isEmpty()) return "[链接] " + title;
                    } catch (Exception ignored) {}
                }
                return "[链接消息]";
            case 9:  return content != null && !content.isEmpty() ? content : "[系统消息]";
            case 10: return "[撤回了一条消息]";
            default:
                if (content == null || content.isEmpty()) return "您有一条新群消息";
                return content.length() > 50 ? content.substring(0, 50) + "..." : content;
        }
    }
}
