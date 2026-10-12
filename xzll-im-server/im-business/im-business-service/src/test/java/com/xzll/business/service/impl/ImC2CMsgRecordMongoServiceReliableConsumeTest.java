package com.xzll.business.service.impl;

import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.exception.MsgNotInsertedException;
import com.xzll.business.repository.ImC2CMsgRecordMongoRepository;
import com.xzll.business.service.C2CSaveResult;
import com.xzll.common.constant.MsgStatusEnum;
import com.xzll.common.pojo.request.C2CReceivedMsgAckAO;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.common.pojo.request.C2CWithdrawMsgAO;
import com.mongodb.client.result.UpdateResult;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Query;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.atLeastOnce;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * ch08批B1：可靠消费核心行为钉。
 * R02：MsgNotInsertedException 必须传播（不被 catch(Exception) 吞掉）；
 * R03：saveC2CMsg 幂等插入三态 + 单调状态守卫 + 已读水位初始终态。
 */
@ExtendWith(MockitoExtension.class)
class ImC2CMsgRecordMongoServiceReliableConsumeTest {

    @Mock
    private MongoTemplate mongoTemplate;

    @Mock
    private ImC2CMsgRecordMongoRepository mongoRepository;

    @Mock
    private RocketMqProducerWrap rocketMqProducerWrap;

    @Mock
    private ChatReadWatermarkService chatReadWatermarkService;

    @InjectMocks
    private ImC2CMsgRecordMongoServiceImpl service;

    private C2CSendMsgAO sendDto() {
        C2CSendMsgAO dto = new C2CSendMsgAO();
        dto.setChatId("chat1");
        dto.setMsgId("100");
        dto.setFromUserId("u1");
        dto.setToUserId("u2");
        dto.setMsgCreateTime(1000L);
        return dto;
    }

    // ---------- R03a：幂等插入三态 ----------

    @Test
    void saveC2CMsg_insertSuccess_returnsInserted() {
        when(chatReadWatermarkService.getWatermark(anyString(), anyString())).thenReturn(0L);
        doNothingInsert();

        C2CSaveResult r = service.saveC2CMsg(sendDto());

        assertEquals(C2CSaveResult.INSERTED, r);
        verify(mongoTemplate).insert(any(ImC2CMsgRecordMongo.class));
    }

    @Test
    void saveC2CMsg_duplicateKey_returnsAlreadyExists_neverOverwrites() {
        when(chatReadWatermarkService.getWatermark(anyString(), anyString())).thenReturn(0L);
        org.mockito.Mockito.doThrow(new DuplicateKeyException("dup"))
            .when(mongoTemplate).insert(any(ImC2CMsgRecordMongo.class));

        C2CSaveResult r = service.saveC2CMsg(sendDto());

        assertEquals(C2CSaveResult.ALREADY_EXISTS, r);
        // 幂等重复：绝不走整文档覆盖的 save（R03 核心断言：迟到插入不得重置终态文档）
        verify(mongoRepository, never()).save(any(ImC2CMsgRecordMongo.class));
    }

    @Test
    void saveC2CMsg_genericFailure_returnsFailed() {
        when(chatReadWatermarkService.getWatermark(anyString(), anyString())).thenReturn(0L);
        org.mockito.Mockito.doThrow(new RuntimeException("mongo down"))
            .when(mongoTemplate).insert(any(ImC2CMsgRecordMongo.class));

        assertEquals(C2CSaveResult.FAILED, service.saveC2CMsg(sendDto()));
    }

    // ---------- R03c：已读水位先于插入 ----------

    @Test
    void saveC2CMsg_watermarkAhead_insertsWithReadTerminalState() {
        when(chatReadWatermarkService.getWatermark("chat1", "u2")).thenReturn(2000L);
        doNothingInsert();

        C2CSaveResult r = service.saveC2CMsg(sendDto());

        assertEquals(C2CSaveResult.INSERTED, r);
        ArgumentCaptor<ImC2CMsgRecordMongo> captor = ArgumentCaptor.forClass(ImC2CMsgRecordMongo.class);
        verify(mongoTemplate).insert(captor.capture());
        assertEquals(MsgStatusEnum.MsgStatus.READED.getCode(), captor.getValue().getMsgStatus(),
            "接收方水位(2000) >= msgCreateTime(1000)，插入即落已读终态");
    }

    @Test
    void saveC2CMsg_watermarkBelowMsgId_insertsWithInitialServerReceived() {
        // ch08批B1审查(P0-1)量纲修正后：水位与 msgId 同域（雪花数值序）。
        // msgId=100，水位=50 → 消息在水位之上，插入保持 SERVER_RECEIVED
        when(chatReadWatermarkService.getWatermark("chat1", "u2")).thenReturn(50L);
        doNothingInsert();

        service.saveC2CMsg(sendDto());

        ArgumentCaptor<ImC2CMsgRecordMongo> captor = ArgumentCaptor.forClass(ImC2CMsgRecordMongo.class);
        verify(mongoTemplate).insert(captor.capture());
        assertEquals(MsgStatusEnum.MsgStatus.SERVER_RECEIVED.getCode(), captor.getValue().getMsgStatus());
    }

    // ---------- R03b：received 单调守卫 ----------

    @Test
    void receivedStatus_queryCarriesMonotonicGuards() {
        when(mongoTemplate.updateFirst(any(Query.class), any(org.springframework.data.mongodb.core.query.Update.class),
            eq(ImC2CMsgRecordMongo.class))).thenReturn(UpdateResult.acknowledged(1, 0L, null));

        C2CReceivedMsgAckAO dto = new C2CReceivedMsgAckAO();
        dto.setChatId("chat1");
        dto.setMsgId("100");
        dto.setMsgStatus(MsgStatusEnum.MsgStatus.UN_READ.getCode());
        assertTrue(service.updateC2CMsgReceivedStatus(dto));

        ArgumentCaptor<Query> captor = ArgumentCaptor.forClass(Query.class);
        verify(mongoTemplate).updateFirst(captor.capture(), any(), eq(ImC2CMsgRecordMongo.class));
        String json = captor.getValue().getQueryObject().toJson().replaceAll("\\s", "");
        assertTrue(json.contains("\"msgStatus\":{\"$lt\":4}"), "送达确认不得覆盖已读终态: " + json);
        assertTrue(json.contains("\"withdrawFlag\":{\"$ne\":1}"), "送达确认不得覆盖已撤回终态: " + json);
    }

    @Test
    void receivedStatus_guardBlockedButExists_returnsTrueWithoutException() {
        // 0 命中（守卫拦下）但文档存在 → 单调语义，返回 true 不抛异常
        when(mongoTemplate.updateFirst(any(Query.class), any(org.springframework.data.mongodb.core.query.Update.class),
            eq(ImC2CMsgRecordMongo.class))).thenReturn(UpdateResult.acknowledged(0, 0L, null));
        when(mongoTemplate.exists(any(Query.class), eq(ImC2CMsgRecordMongo.class))).thenReturn(true);

        C2CReceivedMsgAckAO dto = new C2CReceivedMsgAckAO();
        dto.setChatId("chat1");
        dto.setMsgId("100");
        dto.setMsgStatus(MsgStatusEnum.MsgStatus.UN_READ.getCode());

        assertTrue(service.updateC2CMsgReceivedStatus(dto));
    }

    // ---------- R02：MsgNotInsertedException 传播 ----------

    @Test
    void receivedStatus_spinExhausted_throwsNotInserted_upToWrapper() {
        when(mongoTemplate.updateFirst(any(Query.class), any(org.springframework.data.mongodb.core.query.Update.class),
            eq(ImC2CMsgRecordMongo.class))).thenReturn(UpdateResult.acknowledged(0, 0L, null));
        when(mongoTemplate.exists(any(Query.class), eq(ImC2CMsgRecordMongo.class))).thenReturn(false);

        C2CReceivedMsgAckAO dto = new C2CReceivedMsgAckAO();
        dto.setChatId("chat1");
        dto.setMsgId("100");
        dto.setMsgStatus(MsgStatusEnum.MsgStatus.UN_READ.getCode());

        // R02 核心断言：异常必须逃出服务层（修复前被 catch(Exception)→return false 吞掉）
        assertThrows(MsgNotInsertedException.class, () -> service.updateC2CMsgReceivedStatus(dto));
    }

    @Test
    void withdrawStatus_spinExhausted_throwsNotInserted_upToWrapper() {
        // SEC-18 纵深(3c) 适配：实现改为 findOne 轮询等待插入（mock 默认 null=始终未插入）
        C2CWithdrawMsgAO dto = new C2CWithdrawMsgAO();
        dto.setChatId("chat1");
        dto.setMsgId("100");
        dto.setWithdrawFlag(1);

        assertThrows(MsgNotInsertedException.class, () -> service.updateC2CMsgWithdrawStatus(dto));
    }

    @Test
    void withdrawStatus_updateStillWritesEnumWithdrawn5() {
        when(mongoTemplate.updateFirst(any(Query.class), any(org.springframework.data.mongodb.core.query.Update.class),
            eq(ImC2CMsgRecordMongo.class))).thenReturn(UpdateResult.acknowledged(1, 0L, null));
        // SEC-18 纵深(3c) 适配：撤回前需查得消息并通过归属校验
        ImC2CMsgRecordMongo msg = new ImC2CMsgRecordMongo();
        msg.setChatId("chat1");
        msg.setMsgId("100");
        msg.setFromUserId("111");
        msg.setToUserId("222");
        msg.setMsgCreateTime(System.currentTimeMillis());
        when(mongoTemplate.findOne(any(Query.class), eq(ImC2CMsgRecordMongo.class))).thenReturn(msg);

        C2CWithdrawMsgAO dto = new C2CWithdrawMsgAO();
        dto.setChatId("chat1");
        dto.setMsgId("100");
        dto.setFromUserId("111");
        dto.setWithdrawFlag(1);

        assertTrue(service.updateC2CMsgWithdrawStatus(dto));

        ArgumentCaptor<org.springframework.data.mongodb.core.query.Update> captor =
            ArgumentCaptor.forClass(org.springframework.data.mongodb.core.query.Update.class);
        verify(mongoTemplate, atLeastOnce()).updateFirst(any(Query.class), captor.capture(), eq(ImC2CMsgRecordMongo.class));
        String json = captor.getValue().getUpdateObject().toJson().replaceAll("\\s", "");
        assertTrue(json.contains("\"msgStatus\":5"), "撤回终态 msgStatus=5（枚举化后仍为 5，兼容存量）: " + json);
    }

    private void doNothingInsert() {
        when(mongoTemplate.insert(any(ImC2CMsgRecordMongo.class))).thenReturn(new ImC2CMsgRecordMongo());
    }
}
