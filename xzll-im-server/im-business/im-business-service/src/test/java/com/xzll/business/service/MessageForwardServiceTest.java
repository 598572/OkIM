package com.xzll.business.service;

import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.handler.c2c.C2CSendMsgHandler;
import com.xzll.business.repository.ImC2CMsgRecordMongoRepository;
import com.xzll.business.repository.ImGroupMsgRecordMongoRepository;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.common.util.msgId.SnowflakeIdService;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.util.Optional;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.*;

/**
 * MessageForwardService 单测
 *
 * 主流程：源消息查到 → 复制（重置 msgId/from/to/chatId/timestamp，保留 content/format）
 *        → 通过 C2CSendMsgHandler.sendC2CMsgDeal 入库 + MQ 推送 → 返回新 msgId
 * 分支：源消息不存在 / chatType 不合法 / 越权
 */
@ExtendWith(MockitoExtension.class)
class MessageForwardServiceTest {

    @Mock
    private ImC2CMsgRecordMongoRepository mongoRepository;

    @Mock
    private ImGroupMsgRecordMongoRepository groupRepository;

    @Mock
    private GroupMemberService groupMemberService;

    @Mock
    private SnowflakeIdService snowflakeIdService;

    @Mock
    private C2CSendMsgHandler c2CSendMsgHandler;

    @Mock
    private C2CMsgOnlinePushHelper onlinePushHelper;

    @InjectMocks
    private MessageForwardService service;

    /**
     * 主流程：源消息查到 → 复制成新消息 → 调 sendC2CMsgDeal → 返回新 msgId
     * 关键断言：复制时字段重置/保留正确；走的是 sendC2CMsgDeal（非 mongoTemplate.insert）
     */
    @Test
    void forwardMessage_success_copiesAndRoutesToSendHandler() {
        // Arrange: 源消息存在，转发者是源会话参与者(user100)
        String sourceMsgId = "11111";
        String sourceChatId = "100-1-100-150";     // 源会话: user100 与 user150
        String targetChatId = "100-1-100-200";     // 目标会话: user100 与 user200
        String forwarderId = "100";

        ImC2CMsgRecordMongo sourceMsg = new ImC2CMsgRecordMongo();
        sourceMsg.setMsgId(sourceMsgId);
        sourceMsg.setChatId(sourceChatId);
        sourceMsg.setFromUserId("150");            // 原始发送者是对方
        sourceMsg.setToUserId("100");              // 原始接收者是转发者本人
        sourceMsg.setMsgFormat(1);
        sourceMsg.setMsgContent("hello-world");

        when(mongoRepository.findByMsgId(sourceMsgId)).thenReturn(Optional.of(sourceMsg));
        when(snowflakeIdService.generateSimpleMessageId()).thenReturn("99999");

        // Act
        String newMsgId = service.forwardMessage(sourceMsgId, targetChatId, 1, forwarderId);

        // Assert: 返回的是新生成的 msgId
        assertEquals("99999", newMsgId);

        // Assert: 走的是 C2CSendMsgHandler.sendC2CMsgDeal（不是直接 mongoTemplate.insert）
        ArgumentCaptor<C2CSendMsgAO> captor = ArgumentCaptor.forClass(C2CSendMsgAO.class);
        verify(c2CSendMsgHandler, times(1)).sendC2CMsgDeal(captor.capture());
        verifyNoMoreInteractions(c2CSendMsgHandler);

        // Assert（走查8轮核心修复）：必须向接收方推送（转发绕过 im-connect
        // 入口，不推送则接收方无任何通知）
        verify(onlinePushHelper, times(1)).pushOrOffline(
                any(), any(), any(), any(), any(), any(), any(), any());

        C2CSendMsgAO sent = captor.getValue();
        // 重置字段
        assertEquals("99999", sent.getMsgId(), "msgId 必须重新生成");
        assertEquals(forwarderId, sent.getFromUserId(), "fromUserId 必须是转发者本人");
        assertEquals("200", sent.getToUserId(), "toUserId 必须是目标会话的另一方");
        assertEquals(targetChatId, sent.getChatId(), "chatId 必须是目标会话");
        // 保留字段
        assertEquals(1, sent.getMsgFormat(), "msgFormat 必须保留");
        assertEquals("hello-world", sent.getMsgContent(), "msgContent 必须保留");
    }

    /** 群消息源 → 单聊目标：必须支持（此前只查 C2C 源导致“源消息不存在”） */
    @Test
    void forwardMessage_groupSourceToC2CTarget_success() {
        String sourceMsgId = "22222";
        String sourceGroupId = "g0";
        String targetChatId = "100-1-100-200";
        String forwarderId = "100";

        when(mongoRepository.findByMsgId(sourceMsgId)).thenReturn(Optional.empty());
        ImGroupMsgRecordMongo groupMsg = new ImGroupMsgRecordMongo();
        groupMsg.setMsgId(sourceMsgId);
        groupMsg.setGroupId(sourceGroupId);
        groupMsg.setFromUserId("150");
        groupMsg.setMsgContent("群消息内容");
        groupMsg.setMsgFormat(1);
        when(groupRepository.findByMsgId(sourceMsgId)).thenReturn(Optional.of(groupMsg));
        when(groupMemberService.selectGroupIdsByUserId(forwarderId))
                .thenReturn(java.util.List.of(sourceGroupId));
        when(snowflakeIdService.generateSimpleMessageId()).thenReturn("88888");

        String newMsgId = service.forwardMessage(
                sourceMsgId, targetChatId, 1, forwarderId);

        assertEquals("88888", newMsgId);
        ArgumentCaptor<C2CSendMsgAO> captor = ArgumentCaptor.forClass(C2CSendMsgAO.class);
        verify(c2CSendMsgHandler).sendC2CMsgDeal(captor.capture());
        C2CSendMsgAO sent = captor.getValue();
        assertEquals(targetChatId, sent.getChatId());
        assertEquals("群消息内容", sent.getMsgContent());
        assertEquals(1, sent.getMsgFormat());
    }

    /** 分支：源消息不存在 → IllegalArgumentException + 不调 sendC2CMsgDeal */
    @Test
    void forwardMessage_sourceNotFound_throws() {
        when(mongoRepository.findByMsgId("11111")).thenReturn(Optional.empty());

        assertThrows(IllegalArgumentException.class, () ->
                service.forwardMessage("11111", "100-1-100-200", 1, "100"));

        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    /** 分支：chatType 不是 1（如群聊=2）→ IllegalArgumentException（当前仅支持 C2C） */
    @Test
    void forwardMessage_unsupportedChatType_throws() {
        assertThrows(IllegalArgumentException.class, () ->
                service.forwardMessage("11111", "100-1-100-200", 2, "100"));

        verify(mongoRepository, never()).findByMsgId(any());
        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    /** 分支：chatType 为 null → IllegalArgumentException */
    @Test
    void forwardMessage_nullChatType_throws() {
        assertThrows(IllegalArgumentException.class, () ->
                service.forwardMessage("11111", "100-1-100-200", null, "100"));
    }

    /** 分支：转发者不是目标会话参与者 → 越权 → IllegalArgumentException */
    @Test
    void forwardMessage_userNotParticipantOfTarget_throws() {
        String targetChatId = "100-1-100-200"; // 参与者: 100, 200
        String outsiderId = "999";

        // 即使源消息存在，也必须先校验越权（这里先返回源消息以验证越权分支独立成立）
        ImC2CMsgRecordMongo sourceMsg = new ImC2CMsgRecordMongo();
        sourceMsg.setMsgId("11111");
        when(mongoRepository.findByMsgId("11111")).thenReturn(Optional.of(sourceMsg));

        assertThrows(IllegalArgumentException.class, () ->
                service.forwardMessage("11111", targetChatId, 1, outsiderId));

        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    /** 参数校验：msgId 为空 → IllegalArgumentException */
    @Test
    void forwardMessage_blankMsgId_throws() {
        assertThrows(IllegalArgumentException.class, () ->
                service.forwardMessage("", "100-1-100-200", 1, "100"));
    }

    /** 参数校验：targetChatId 为空 → IllegalArgumentException */
    @Test
    void forwardMessage_blankTargetChatId_throws() {
        assertThrows(IllegalArgumentException.class, () ->
                service.forwardMessage("11111", "", 1, "100"));
    }
}
