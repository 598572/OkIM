package com.xzll.business.service.impl;

import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.repository.ImC2CMsgRecordMongoRepository;
import com.xzll.common.pojo.request.C2CWithdrawMsgAO;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Query;
import org.springframework.data.mongodb.core.query.Update;

import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * fix-withdraw-offline-push：C2C socket 撤回补 msgStatus=5（对齐 REST MessageWithdrawService）。
 * 聚焦 updateFirst 的 Update 内容（updateFirst 在 sendDataSyncMessage 之前执行）。
 */
@ExtendWith(MockitoExtension.class)
class ImC2CMsgRecordMongoServiceImplWithdrawTest {

    @Mock
    private MongoTemplate mongoTemplate;

    @Mock
    private ImC2CMsgRecordMongoRepository mongoRepository;

    @Mock
    private RocketMqProducerWrap rocketMqProducerWrap;

    @InjectMocks
    private ImC2CMsgRecordMongoServiceImpl service;

    @Test
    void updateC2CMsgWithdrawStatus_setsMsgStatus5_aligningWithRest() {
        // SEC-18 纵深(3c) 适配：撤回前需查得消息并通过归属校验
        ImC2CMsgRecordMongo msg = new ImC2CMsgRecordMongo();
        msg.setChatId("chat1");
        msg.setMsgId("msg1");
        msg.setFromUserId("111");
        msg.setToUserId("222");
        msg.setMsgCreateTime(System.currentTimeMillis());
        when(mongoTemplate.findOne(any(Query.class), eq(ImC2CMsgRecordMongo.class))).thenReturn(msg);

        C2CWithdrawMsgAO dto = new C2CWithdrawMsgAO();
        dto.setChatId("chat1");
        dto.setMsgId("msg1");
        dto.setFromUserId("111");
        dto.setWithdrawFlag(1);

        service.updateC2CMsgWithdrawStatus(dto);

        ArgumentCaptor<Update> captor = ArgumentCaptor.forClass(Update.class);
        verify(mongoTemplate).updateFirst(any(), captor.capture(), eq(ImC2CMsgRecordMongo.class));
        String json = captor.getValue().getUpdateObject().toJson().replaceAll("\\s", "");
        assertTrue(json.contains("\"msgStatus\":5"), "socket 撤回应补 msgStatus=5 对齐 REST: " + json);
        assertTrue(json.contains("\"withdrawFlag\":1"), json);
    }
}
