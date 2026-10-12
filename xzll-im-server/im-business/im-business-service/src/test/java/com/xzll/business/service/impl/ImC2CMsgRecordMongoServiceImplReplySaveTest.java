package com.xzll.business.service.impl;

import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.repository.ImC2CMsgRecordMongoRepository;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.mongodb.core.MongoTemplate;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * fix-chat-write-feedback §3 回复引用：saveC2CMsg 落库 reply 字段
 * （spec 要求 Mongo 中回复消息带引用字段 quote/reply）。
 *
 * 断言：C2CSendMsgAO 携带的 replyTo* 字段透传到 Mongo 实体。
 */
@ExtendWith(MockitoExtension.class)
class ImC2CMsgRecordMongoServiceImplReplySaveTest {

    @Mock
    private ImC2CMsgRecordMongoRepository mongoRepository;

    @Mock
    private MongoTemplate mongoTemplate;

    @Mock
    private ChatReadWatermarkService chatReadWatermarkService;

    @Mock
    private com.xzll.business.cluster.mq.RocketMqProducerWrap rocketMqProducerWrap;

    @InjectMocks
    private ImC2CMsgRecordMongoServiceImpl service;

    @Test
    void saveC2CMsg_persistsReplyFields() {
        C2CSendMsgAO dto = new C2CSendMsgAO();
        dto.setChatId("100-1-1001-1002");
        dto.setMsgId("999");
        dto.setFromUserId("1001");
        dto.setToUserId("1002");
        dto.setMsgFormat(1);
        dto.setMsgContent("回复内容");
        dto.setMsgCreateTime(System.currentTimeMillis());
        dto.setReplyToMsgId("888");
        dto.setReplyToContent("被引用原文");
        dto.setReplyToUserId("777");
        dto.setReplyToNickname("张三");

        when(mongoTemplate.insert(any(ImC2CMsgRecordMongo.class)))
                .thenReturn(new ImC2CMsgRecordMongo());
        when(chatReadWatermarkService.getWatermark(any(), any())).thenReturn(0L);

        com.xzll.business.service.C2CSaveResult result = service.saveC2CMsg(dto);

        assertTrue(result.isPersisted());
        ArgumentCaptor<ImC2CMsgRecordMongo> captor =
                ArgumentCaptor.forClass(ImC2CMsgRecordMongo.class);
        verify(mongoTemplate).insert(captor.capture());
        ImC2CMsgRecordMongo saved = captor.getValue();
        assertEquals("888", saved.getReplyToMsgId());
        assertEquals("被引用原文", saved.getReplyToContent());
        assertEquals("777", saved.getReplyToUserId());
        assertEquals("张三", saved.getReplyToNickname());
    }
}
