package com.xzll.business.handler.c2c;

import com.xzll.business.exception.MsgPersistFailedException;
import com.xzll.business.service.C2CSaveResult;
import com.xzll.business.service.ChatListService;
import com.xzll.business.service.ImC2CMsgRecordService;
import com.xzll.business.service.impl.ServerAckSimpleRetryService;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.mockito.junit.jupiter.MockitoSettings;
import org.mockito.quality.Strictness;

import java.util.concurrent.CompletableFuture;

import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * ch08批B1(R01)：单聊保存失败必须抛异常转 MQ 重试；
 * R03：幂等重复跳过有状态副作用（元数据），但补发幂等安全的 ServerAck。
 */
@ExtendWith(MockitoExtension.class)
@MockitoSettings(strictness = Strictness.LENIENT)
class C2CSendMsgHandlerB1Test {

    @Mock
    private ImC2CMsgRecordService imC2CMsgRecordService;

    @Mock
    private ServerAckSimpleRetryService serverAckSimpleRetryService;

    @Mock
    private ChatListService chatListService;

    @InjectMocks
    private C2CSendMsgHandler handler;

    private C2CSendMsgAO dto;

    @BeforeEach
    void setUp() {
        dto = new C2CSendMsgAO();
        dto.setChatId("chat1");
        dto.setMsgId("100");
        dto.setClientMsgId("550e8400-e29b-41d4-a716-446655440000");
        dto.setFromUserId("1001");
        dto.setToUserId("1002");
        dto.setMsgCreateTime(1000L);
        when(serverAckSimpleRetryService.sendServerAckWithRetry(any()))
            .thenReturn(CompletableFuture.completedFuture(true));
    }

    @Test
    void persistFailed_throws_forReconsume() {
        when(imC2CMsgRecordService.saveC2CMsg(any())).thenReturn(C2CSaveResult.FAILED);

        assertThrows(MsgPersistFailedException.class, () -> handler.sendC2CMsgDeal(dto));

        // 失败不得再触发元数据更新与 ACK（消息本身要重试）
        verify(chatListService, never()).updateChatListMetadata(anyString(), anyString(), anyString(), anyString(), eq(1000L));
        verify(serverAckSimpleRetryService, never()).sendServerAckWithRetry(any());
    }

    @Test
    void alreadyExists_skipsMetadata_butStillAcksIdempotently() {
        when(imC2CMsgRecordService.saveC2CMsg(any())).thenReturn(C2CSaveResult.ALREADY_EXISTS);

        handler.sendC2CMsgDeal(dto);

        // 有状态副作用跳过：未读不重复递增
        verify(chatListService, never()).updateChatListMetadata(anyString(), anyString(), anyString(), anyString(), eq(1000L));
        // ServerAck 幂等安全可补发：闭合"落库成功但崩溃未发 ACK"窗口
        verify(serverAckSimpleRetryService).sendServerAckWithRetry(any());
    }

    @Test
    void inserted_fullChainRuns() {
        when(imC2CMsgRecordService.saveC2CMsg(any())).thenReturn(C2CSaveResult.INSERTED);

        handler.sendC2CMsgDeal(dto);

        verify(chatListService).updateChatListMetadata("1002", "chat1", "100", "1001", 1000L);
        verify(serverAckSimpleRetryService).sendServerAckWithRetry(any());
    }
}
