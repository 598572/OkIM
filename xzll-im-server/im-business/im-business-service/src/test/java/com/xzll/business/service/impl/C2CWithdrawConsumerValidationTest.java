package com.xzll.business.service.impl;

import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.exception.WithdrawRejectedException;
import com.xzll.business.repository.ImC2CMsgRecordMongoRepository;
import com.xzll.common.pojo.request.C2CWithdrawMsgAO;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.mockito.junit.jupiter.MockitoSettings;
import org.mockito.quality.Strictness;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Query;

import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

/**
 * SEC-18 纵深(3c)：C2C 撤回消费端归属+时间窗校验（对齐 HTTP 链 MessageWithdrawService）。
 * 操作者 ∈ {消息 from,to}；msgCreateTime 距 now ≤2 分钟；违反 → WithdrawRejectedException
 * （不可重试拒绝，由 handler 转正常 ack，防毒消息循环）。
 */
@ExtendWith(MockitoExtension.class)
@MockitoSettings(strictness = Strictness.LENIENT)
class C2CWithdrawConsumerValidationTest {

    private static final String CHAT_ID = "200-1-111-222";
    private static final String MSG_ID = "990001";

    @Mock
    private MongoTemplate mongoTemplate;

    @Mock
    private ImC2CMsgRecordMongoRepository mongoRepository;

    @Mock
    private RocketMqProducerWrap rocketMqProducerWrap;

    @InjectMocks
    private ImC2CMsgRecordMongoServiceImpl service;

    private ImC2CMsgRecordMongo storedMsg(long createTime) {
        ImC2CMsgRecordMongo msg = new ImC2CMsgRecordMongo();
        msg.setChatId(CHAT_ID);
        msg.setMsgId(MSG_ID);
        msg.setFromUserId("111");
        msg.setToUserId("222");
        msg.setMsgCreateTime(createTime);
        return msg;
    }

    private C2CWithdrawMsgAO withdrawDto(String operator) {
        C2CWithdrawMsgAO dto = new C2CWithdrawMsgAO();
        dto.setChatId(CHAT_ID);
        dto.setMsgId(MSG_ID);
        dto.setFromUserId(operator);
        dto.setWithdrawFlag(1);
        return dto;
    }

    private void stubStoredMessage(ImC2CMsgRecordMongo msg) {
        when(mongoTemplate.findOne(any(Query.class), eq(ImC2CMsgRecordMongo.class))).thenReturn(msg);
        com.mongodb.client.result.UpdateResult result = mock(com.mongodb.client.result.UpdateResult.class);
        when(result.getMatchedCount()).thenReturn(1L);
        // lenient：拒绝/竞态用例不触达 updateFirst（strict-stubs 兼容）
        org.mockito.Mockito.lenient().when(mongoTemplate.updateFirst(any(Query.class),
                any(org.springframework.data.mongodb.core.query.Update.class),
                eq(ImC2CMsgRecordMongo.class))).thenReturn(result);
    }

    /** 会话外操作者（999∉{111,222}）→ 拒绝 */
    @Test
    void sec18c_nonParticipantWithdrawRejected() {
        stubStoredMessage(storedMsg(System.currentTimeMillis() - 30_000L));

        WithdrawRejectedException ex = assertThrows(WithdrawRejectedException.class,
                () -> service.updateC2CMsgWithdrawStatus(withdrawDto("999")));

        assertTrue(ex.getMessage().contains("参与方"));
    }

    /** 超 2 分钟时间窗 → 拒绝 */
    @Test
    void sec18c_expiredWithdrawRejected() {
        stubStoredMessage(storedMsg(System.currentTimeMillis() - 3 * 60 * 1000L));

        WithdrawRejectedException ex = assertThrows(WithdrawRejectedException.class,
                () -> service.updateC2CMsgWithdrawStatus(withdrawDto("111")));

        assertTrue(ex.getMessage().contains("时间窗"));
    }

    /** 发送者本人 2 分钟内 → 通过 */
    @Test
    void sec18c_senderInTimeWindowSucceeds() {
        stubStoredMessage(storedMsg(System.currentTimeMillis() - 30_000L));

        assertTrue(service.updateC2CMsgWithdrawStatus(withdrawDto("111")));
    }

    /** 接收方（to）也在参与方集合内 → 通过（任务卡口径：操作者 ∈ {from,to}） */
    @Test
    void sec18c_receiverInTimeWindowSucceeds() {
        stubStoredMessage(storedMsg(System.currentTimeMillis() - 30_000L));

        assertTrue(service.updateC2CMsgWithdrawStatus(withdrawDto("222")));
    }

    /** 消息不存在（竞态窗口耗尽）→ 保持既有 MsgNotInsertedException 可重试语义 */
    @Test
    void sec18c_messageStillMissingKeepsRetryableSemantics() {
        when(mongoTemplate.findOne(any(Query.class), eq(ImC2CMsgRecordMongo.class))).thenReturn(null);

        org.junit.jupiter.api.Assertions.assertThrows(
                com.xzll.business.exception.MsgNotInsertedException.class,
                () -> service.updateC2CMsgWithdrawStatus(withdrawDto("111")));
    }
}
