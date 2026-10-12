package com.xzll.business.service;

import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.handler.c2c.C2CSendMsgHandler;
import com.xzll.business.repository.ImGroupMsgRecordMongoRepository;
import com.xzll.business.repository.ImC2CMsgRecordMongoRepository;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.common.util.ChatIdUtils;
import com.xzll.common.util.msgId.SnowflakeIdService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.apache.commons.lang3.StringUtils;
import org.springframework.stereotype.Service;

import java.util.Optional;
import java.util.UUID;

/**
 * 逐条转发 Service
 *
 * 对标微信"逐条转发"：将一条消息原样（保留 msgContent/msgFormat）转发到目标会话，
 * 重置 msgId/fromUserId/toUserId/chatId/timestamp，并复用 {@link C2CSendMsgHandler#sendC2CMsgDeal}
 * 走与正常发送相同的入库 + 会话列表更新 + ACK + MQ 推送链路（目标会话才能在线收到）。
 *
 * 与 {@link MergeForwardService}（合并转发）的区别：
 * - 合并转发：多条消息 → 一条 msgType=9 的合并消息，只 mongoTemplate.insert 写库，不走推送链路（已知缺陷）
 * - 逐条转发：一条消息 → 复制成新消息，走完整 sendC2CMsgDeal 链路
 *
 * body 契约（客户端不传 sourceChatId）：{ msgId, targetChatId, chatType }
 * 服务端按 msgId 反查源会话（msgId 全局唯一，已在 ImC2CMsgRecordMongo 上 @Indexed）。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class MessageForwardService {

    private final ImC2CMsgRecordMongoRepository mongoRepository;
    private final ImGroupMsgRecordMongoRepository groupRepository;
    private final GroupMemberService groupMemberService;
    private final SnowflakeIdService snowflakeIdService;
    private final C2CSendMsgHandler c2CSendMsgHandler;
    private final C2CMsgOnlinePushHelper onlinePushHelper;

    /**
     * 逐条转发消息（当前仅支持 C2C）。
     *
     * @param msgId        源消息ID
     * @param targetChatId 目标会话ID
     * @param chatType     会话类型 (1=C2C)
     * @param userId       当前操作用户ID（来自token，网关注入到 X-User-Id 头）
     * @return 新消息ID
     * @throws IllegalArgumentException 参数为空 / chatType 不合法 / 源消息不存在 / 转发者不是目标会话参与者
     */
    public String forwardMessage(String msgId, String targetChatId, Integer chatType, String userId) {
        // 1. 参数校验
        if (StringUtils.isBlank(msgId)) {
            throw new IllegalArgumentException("msgId 不能为空");
        }
        if (StringUtils.isBlank(targetChatId)) {
            throw new IllegalArgumentException("targetChatId 不能为空");
        }
        if (chatType == null) {
            throw new IllegalArgumentException("chatType 不能为空");
        }
        if (chatType != 1) {
            // 当前仅支持 C2C（chatType=1）；群聊转发需走 group 发送链路，暂未实现
            throw new IllegalArgumentException("暂不支持该 chatType 的转发: " + chatType);
        }

        log.info("[逐条转发] 开始 - msgId={}, targetChatId={}, chatType={}, userId={}",
                msgId, targetChatId, chatType, userId);

        Long forwarderIdLong = Long.parseLong(userId);

        // 2. 按 msgId 反查源消息（客户端不传 sourceChatId，msgId 全局唯一；支持 C2C 与群消息源）
        String sourceContent;
        Integer sourceFormat;
        Optional<ImC2CMsgRecordMongo> sourceOpt = mongoRepository.findByMsgId(msgId);
        if (sourceOpt.isPresent()) {
            ImC2CMsgRecordMongo sourceMsg = sourceOpt.get();
            // 3a. 校验越权：转发者必须是源 C2C 会话参与者
            ChatIdUtils.ChatIdInfo sourceInfo = ChatIdUtils.parseChatId(sourceMsg.getChatId());
            if (!sourceInfo.getUserId1().equals(forwarderIdLong)
                    && !sourceInfo.getUserId2().equals(forwarderIdLong)) {
                throw new IllegalArgumentException("转发者不是源会话参与者，禁止越权转发");
            }
            sourceContent = sourceMsg.getMsgContent();
            sourceFormat = sourceMsg.getMsgFormat();
        } else {
            Optional<ImGroupMsgRecordMongo> groupOpt = groupRepository.findByMsgId(msgId);
            if (groupOpt.isEmpty()) {
                throw new IllegalArgumentException("源消息不存在: " + msgId);
            }
            ImGroupMsgRecordMongo groupMsg = groupOpt.get();
            // 3b. 校验越权：转发者必须是源群成员
            if (!groupMemberService.selectGroupIdsByUserId(userId)
                    .contains(groupMsg.getGroupId())) {
                throw new IllegalArgumentException("转发者不是源群成员，禁止越权转发");
            }
            sourceContent = groupMsg.getMsgContent();
            sourceFormat = groupMsg.getMsgFormat();
        }

        // 4. 校验目标会话（单聊）+ 推导 toUserId：转发者必须属于目标会话
        ChatIdUtils.ChatIdInfo targetInfo = ChatIdUtils.parseChatId(targetChatId);
        if (!ImConstant.ChatType.C2C.equals(targetInfo.getChatType())) {
            throw new IllegalArgumentException("targetChatId 不是单聊会话: " + targetChatId);
        }
        Long toUserIdLong;
        if (targetInfo.getUserId1().equals(forwarderIdLong)) {
            toUserIdLong = targetInfo.getUserId2();
        } else if (targetInfo.getUserId2().equals(forwarderIdLong)) {
            toUserIdLong = targetInfo.getUserId1();
        } else {
            throw new IllegalArgumentException("转发者不是目标会话参与者，禁止越权转发");
        }
        String toUserId = String.valueOf(toUserIdLong);

        // 5. 生成新 msgId（雪花），复制源消息（重置身份/时间字段，保留 content/format）
        String newMsgId = snowflakeIdService.generateSimpleMessageId();
        // 必须保留横线：ProtoConverterUtil.uuidStringToBytes 用 UUID.fromString 解析，
        // 无横线 32 位串会抛 Invalid UUID string（转发假失败实锤）
        String clientMsgId = UUID.randomUUID().toString();

        C2CSendMsgAO dto = new C2CSendMsgAO();
        dto.setMsgId(newMsgId);
        dto.setClientMsgId(clientMsgId);
        dto.setFromUserId(userId);                  // 转发者本人成为新消息的发送者
        dto.setToUserId(toUserId);                  // 目标会话的另一方
        dto.setChatId(targetChatId);
        dto.setMsgContent(sourceContent);
        dto.setMsgFormat(sourceFormat);
        dto.setMsgCreateTime(System.currentTimeMillis());
        dto.setRetryMsgFlag(0);

        // 6. 复用单聊发送链路：入库 + 会话列表更新 + ACK
        //    注意：sendC2CMsgDeal 本身不向接收方推送（正常消息的推送是 im-connect
        //    在 WebSocket 入口做的，HTTP 转发绕过了它——真机实锤「转发后接收方
        //    无任何通知，必须刷新才看到」）。这里补齐：在线 gRPC 推 + 离线补投 event
        //    （照抄 VideoCallServiceImpl.sendOneCallMsg 的通路）。
        c2CSendMsgHandler.sendC2CMsgDeal(dto);

        // 7. 在线推接收方；离线（push=false）走 C2C_OFF_LINE_MSG event 补投
        boolean online = onlinePushHelper.pushOrOffline(
                clientMsgId, newMsgId, userId, toUserId, targetChatId,
                sourceContent, sourceFormat, dto.getMsgCreateTime());

        log.info("[逐条转发] 完成 - sourceMsgId={}, newMsgId={}, targetChatId={}, fromUserId={}, toUserId={}, online={}",
                msgId, newMsgId, targetChatId, userId, toUserId, online);

        return newMsgId;
    }
}
