package com.xzll.business.service.impl;

import com.xzll.business.dto.request.ChatHistoryQueryDTO;
import com.xzll.business.dto.response.ChatHistoryResponseDTO;
import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.repository.ImC2CMsgRecordMongoRepository;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Query;

import java.util.Collections;
import java.util.Date;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.when;

/**
 * fix-chat-write-feedback §3 回复引用：历史查询 VO 携带 replyInfo
 * （SDK _parseReplyInfoFromJson 期望 JSON key：replyMsgId/replyContent/replyFrom/replyFromNickname）。
 */
@ExtendWith(MockitoExtension.class)
class ImC2CChatHistoryReplyVOTest {

    @Mock
    private ImC2CMsgRecordMongoRepository mongoRepository;

    @Mock
    private MongoTemplate mongoTemplate;

    @InjectMocks
    private ImC2CMsgRecordMongoServiceImpl service;

    @Test
    void queryChatHistory_voCarriesReplyInfo() {
        ImC2CMsgRecordMongo mongo = new ImC2CMsgRecordMongo();
        mongo.setId("100-1-1001-1002_999");
        mongo.setChatId("100-1-1001-1002");
        mongo.setMsgId("999");
        mongo.setFromUserId("1001");
        mongo.setToUserId("1002");
        mongo.setMsgFormat(1);
        mongo.setMsgContent("回复内容");
        mongo.setMsgCreateTime(System.currentTimeMillis());
        mongo.setMsgStatus(1);
        mongo.setWithdrawFlag(0);
        mongo.setReplyToMsgId("888");
        mongo.setReplyToContent("被引用原文");
        mongo.setReplyToUserId("777");
        mongo.setReplyToNickname("张三");
        mongo.setCreateTime(new Date());
        mongo.setUpdateTime(new Date());

        when(mongoTemplate.find(any(Query.class), eq(ImC2CMsgRecordMongo.class)))
                .thenReturn(Collections.singletonList(mongo));

        ChatHistoryQueryDTO queryDTO = new ChatHistoryQueryDTO();
        queryDTO.setChatId("100-1-1001-1002");
        queryDTO.setUserId("1002");
        queryDTO.setPageSize(50);
        queryDTO.setReverse(true);

        ChatHistoryResponseDTO resp = service.queryChatHistory(queryDTO);

        assertNotNull(resp.getMessages());
        assertEquals(1, resp.getMessages().size());
        ChatHistoryResponseDTO.ChatMessageVO vo = resp.getMessages().get(0);
        assertNotNull(vo.getReplyInfo());
        assertEquals("888", vo.getReplyInfo().getReplyMsgId());
        assertEquals("被引用原文", vo.getReplyInfo().getReplyContent());
        assertEquals("777", vo.getReplyInfo().getReplyFrom());
        assertEquals("张三", vo.getReplyInfo().getReplyFromNickname());
    }
}
