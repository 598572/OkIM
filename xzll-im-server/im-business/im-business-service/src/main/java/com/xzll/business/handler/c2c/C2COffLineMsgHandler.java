package com.xzll.business.handler.c2c;

import com.xzll.business.service.ChatListService;
import com.xzll.business.service.ImC2CMsgRecordService;
import com.xzll.business.service.MobPushService;
import com.xzll.business.service.NotificationSettingsService;
import com.xzll.business.service.ConversationSettingsService;
import com.xzll.business.service.impl.ServerAckSimpleRetryService;
import com.xzll.common.constant.MsgStatusEnum;
import com.xzll.common.pojo.request.C2COffLineMsgAO;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.common.util.ProtoConverterUtil;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

import jakarta.annotation.Resource;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.CompletableFuture;

/**
 * @Author: hzz
 * @Date: 2024/6/16 20:23:33
 * @Description: 离线消息处理器 - 已升级为gRPC
 */
@Slf4j
@Component
public class C2COffLineMsgHandler {
    
    @org.springframework.beans.factory.annotation.Autowired(required = false)
    private ImC2CMsgRecordService imC2CMsgRecordService;

    @Resource
    private ServerAckSimpleRetryService serverAckSimpleRetryService;
    
    @Resource
    private ChatListService chatListService;

    @Resource
    private MobPushService mobPushService;

    @Resource
    private NotificationSettingsService notificationSettingsService;

    @Resource
    private ConversationSettingsService conversationSettingsService;

    // ch08批C：与 connect 侧同名配置键——ACK 前移开启时 business 停发 ServerAckPush
    @org.springframework.beans.factory.annotation.Value("${im.connect.ack.early-ack-enabled:false}")
    private boolean earlyAckEnabled;


    /**
     * 离线消息处理 - 更新消息状态为离线并发送服务端ACK
     * 
     * 完整流程：
     * 1. 更新会话记录
     * 2. 更新HBase消息状态为"离线"
     * 3. 【新增】更新Redis会话列表元数据（接收方）
     * 4. 发送服务端ACK给发送方
     *
     * 注：不再保存到Redis离线消息队列，客户端登录后主动调用会话列表接口获取
     */
    public void sendC2CMsgDeal(C2COffLineMsgAO dto) {
        log.debug("【C2COffLineMsgHandler开始】处理离线消息 - clientMsgId: {}, msgId: {}, from: {}, to: {}, status: {}",
            dto.getClientMsgId(), dto.getMsgId(), dto.getFromUserId(), dto.getToUserId(), dto.getMsgStatus());

        // 2. 更新消息状态为离线（ch08批B1(R01)：失败抛异常转 MQ 重试；MsgNotInsertedException 在服务内已直接重抛）
        boolean updateMsg = imC2CMsgRecordService.updateC2CMsgOffLineStatus(dto);
        log.debug("【C2COffLineMsgHandler-消息状态更新】Mongodb消息状态更新结果: {} - clientMsgId: {}, msgId: {}, status: {}",
                updateMsg, dto.getClientMsgId(), dto.getMsgId(), dto.getMsgStatus());
        if (!updateMsg) {
            throw new com.xzll.business.exception.MsgPersistFailedException(
                    "离线消息状态更新失败 - clientMsgId: " + dto.getClientMsgId() + ", msgId: " + dto.getMsgId());
        }
        
        // 3. 【关键】更新Redis会话列表元数据（接收方）
        try {
            chatListService.updateChatListMetadata(
                dto.getToUserId(),  // 接收方
                dto.getChatId(),
                dto.getMsgId(),
                dto.getFromUserId(),
                dto.getMsgCreateTime()
            );
            log.debug("【C2COffLineMsgHandler-会话列表更新】更新接收方会话列表元数据成功 - toUserId: {}, chatId: {}, msgId: {}",
                dto.getToUserId(), dto.getChatId(), dto.getMsgId());
        } catch (Exception e) {
            log.error("【C2COffLineMsgHandler-会话列表失败】更新接收方会话列表元数据失败 - toUserId: {}, chatId: {}, msgId: {}",
                dto.getToUserId(), dto.getChatId(), dto.getMsgId(), e);
        }

        // 3.5 【新增】通过MobPush推送离线消息通知（失败不影响主流程）
        try {
            // 免打扰：该会话被接收方静音则不弹推送
            if (mobPushService.isEnabled()
                    && !conversationSettingsService.isMuted(dto.getToUserId(), dto.getChatId())
                    && notificationSettingsService.isPushAllowed(dto.getToUserId(), "c2c")) {
                Map<String, String> extras = new HashMap<>();
                extras.put("type", "c2c_message");
                extras.put("msgId", dto.getMsgId());
                extras.put("fromUserId", dto.getFromUserId());
                extras.put("chatId", dto.getChatId());
                String pushContent = buildPushContent(dto.getMsgFormat(), dto.getMsgContent());
                mobPushService.pushToAlias(
                    dto.getToUserId(),
                    "新消息",
                    pushContent,
                    extras
                );
                log.debug("【C2COffLineMsgHandler-MobPush】离线推送已发送 - toUserId: {}, msgId: {}",
                    dto.getToUserId(), dto.getMsgId());
            }
        } catch (Exception e) {
            log.error("【C2COffLineMsgHandler-MobPush】离线推送失败(不影响主流程) - toUserId: {}, msgId: {}",
                dto.getToUserId(), dto.getMsgId(), e);
        }

        // 4. 发送服务端ACK（只有在会话和消息状态更新成功后）
        // ch08批C：ACK 前移开启时 connect 已确认发送方，business 停发
        if (updateMsg && earlyAckEnabled) {
            if (log.isDebugEnabled()) {
                log.debug("【C2COffLineMsgHandler-ACK前移】connect 已提前确认，business 跳过 ServerAck - msgId: {}", dto.getMsgId());
            }
        } else if (updateMsg) {
            log.debug("【C2COffLineMsgHandler-构建ACK】开始构建服务端ACK - clientMsgId: {}, msgId: {}, from: {}, to: {}",
                dto.getClientMsgId(), dto.getMsgId(), dto.getFromUserId(), dto.getToUserId());
            
            // 发送服务端ACK（优化后：string->bytes/fixed64，删除chatId/ackTextDesc）
            com.xzll.grpc.ServerAckPush ackPush = com.xzll.grpc.ServerAckPush.newBuilder()
                    .setClientMsgId(ProtoConverterUtil.uuidStringToBytes(dto.getClientMsgId())) // string -> bytes
                    .setMsgId(ProtoConverterUtil.snowflakeStringToLong(dto.getMsgId())) // string -> fixed64
                    // chatId已从proto删除
                    .setToUserId(ProtoConverterUtil.snowflakeStringToLong(dto.getFromUserId())) // string -> fixed64
                    // ackTextDesc已从proto删除
                    .setMsgReceivedStatus(MsgStatusEnum.MsgStatus.SERVER_RECEIVED.getCode())
                    .setReceiveTime(System.currentTimeMillis()) // long -> fixed64（proto定义）
                    .build();
            
            log.debug("【C2COffLineMsgHandler-ACK构建完成】ServerAckPush构建完成 - clientMsgId: {}, msgId: {}, toUserId: {}, status: {}",
                ProtoConverterUtil.bytesToUuidString(ackPush.getClientMsgId()), ackPush.getMsgId(), ackPush.getToUserId(), ackPush.getMsgReceivedStatus());
                    
            // 使用MQ重试server ack消息
            CompletableFuture<Boolean> future = serverAckSimpleRetryService.sendServerAckWithRetry(ackPush);
            future.whenComplete((success, throwable) -> {
                if (throwable != null) {
                    log.error("【C2COffLineMsgHandler-ACK重试异常】离线消息服务端ACK(MQ重试)异常 - clientMsgId: {}, msgId: {}, error: {}", 
                        dto.getClientMsgId(), dto.getMsgId(), throwable.getMessage(), throwable);
                } else if (success) {
                    log.debug("【C2COffLineMsgHandler-ACK发送成功】离线消息服务端ACK发送成功 - clientMsgId: {}, msgId: {}, from: {}, to: {}",
                        dto.getClientMsgId(), dto.getMsgId(), dto.getFromUserId(), dto.getToUserId());
                } else {
                    log.error("【C2COffLineMsgHandler-ACK最终失败】离线消息服务端ACK(MQ重试)最终失败 - clientMsgId: {}, msgId: {}, from: {}, to: {}", 
                        dto.getClientMsgId(), dto.getMsgId(), dto.getFromUserId(), dto.getToUserId());
                }
            });
        }

        log.debug("【C2COffLineMsgHandler完成】离线消息处理完成 - clientMsgId: {}, msgId: {}",
            dto.getClientMsgId(), dto.getMsgId());
    }
    
    /**
     * 将C2COffLineMsgAO转换为C2CSendMsgAO（用于会话保存）
     */
    private C2CSendMsgAO convertToC2CSendMsgAO(C2COffLineMsgAO offLineMsgAO) {
        C2CSendMsgAO sendMsgAO = new C2CSendMsgAO();
        sendMsgAO.setClientMsgId(offLineMsgAO.getClientMsgId());
        sendMsgAO.setMsgId(offLineMsgAO.getMsgId());
        sendMsgAO.setFromUserId(offLineMsgAO.getFromUserId());
        sendMsgAO.setToUserId(offLineMsgAO.getToUserId());
        sendMsgAO.setMsgFormat(offLineMsgAO.getMsgFormat());
        sendMsgAO.setMsgContent(offLineMsgAO.getMsgContent());
        sendMsgAO.setMsgCreateTime(offLineMsgAO.getMsgCreateTime());
        sendMsgAO.setChatId(offLineMsgAO.getChatId());
        return sendMsgAO;
    }

    /**
     * 构建推送内容预览（按消息类型返回友好描述）
     * format: 1=文本 2=语音 3=位置 4=图片 5=视频 6=文件 7=表情 8=链接 9=系统 10=撤回
     */
    private String buildPushContent(Integer msgFormat, String content) {
        int format = msgFormat != null ? msgFormat : 1;
        switch (format) {
            case 1:  // TEXT
                if (content == null || content.isEmpty()) return "您有一条新消息";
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
                if (content == null || content.isEmpty()) return "您有一条新消息";
                return content.length() > 50 ? content.substring(0, 50) + "..." : content;
        }
    }

}
