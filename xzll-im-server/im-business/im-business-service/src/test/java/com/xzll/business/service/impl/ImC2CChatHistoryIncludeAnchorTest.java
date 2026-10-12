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

import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Optional;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.when;

/**
 * M1-a 单聊 includeAnchor 同构：C2C 历史查询把 lastMsgId 指向的锚点消息补进本页
 * （引用跳转场景客户端没有锚点副本）。验证四个不变量：
 * ① 倒序页锚点并入头部；② 锚点受查询时间窗（清空水位）约束，水位前不得借跳转绕过；
 * ③ 正序页锚点并入尾部；④ 锚点不占分页额度，nextLastMsgId 不被锚点污染。
 */
@ExtendWith(MockitoExtension.class)
class ImC2CChatHistoryIncludeAnchorTest {

    private static final String CHAT_ID = "100-1-1001-1002";
    private static final String ANCHOR_MSG_ID = "999";
    private static final String DOC_ID = CHAT_ID + "_" + ANCHOR_MSG_ID;

    @Mock
    private ImC2CMsgRecordMongoRepository mongoRepository;

    @Mock
    private MongoTemplate mongoTemplate;

    @InjectMocks
    private ImC2CMsgRecordMongoServiceImpl service;

    private ImC2CMsgRecordMongo msg(String msgId, long time) {
        ImC2CMsgRecordMongo m = new ImC2CMsgRecordMongo();
        m.setId(CHAT_ID + "_" + msgId);
        m.setChatId(CHAT_ID);
        m.setMsgId(msgId);
        m.setFromUserId("1001");
        m.setToUserId("1002");
        m.setMsgFormat(1);
        m.setMsgContent("内容" + msgId);
        m.setMsgCreateTime(time);
        m.setMsgStatus(2);
        m.setWithdrawFlag(0);
        return m;
    }

    private ChatHistoryQueryDTO dto(boolean reverse, boolean includeAnchor) {
        ChatHistoryQueryDTO dto = new ChatHistoryQueryDTO();
        dto.setChatId(CHAT_ID);
        dto.setUserId("1002");
        dto.setLastMsgId(ANCHOR_MSG_ID);
        dto.setPageSize(50);
        dto.setReverse(reverse);
        dto.setIncludeAnchor(includeAnchor);
        return dto;
    }

    @Test
    void anchorPrependedToHeadOfReversePage() {
        long t = 1_700_000_000_000L;
        when(mongoRepository.findById(DOC_ID)).thenReturn(Optional.of(msg(ANCHOR_MSG_ID, t)));
        when(mongoTemplate.find(any(Query.class), eq(ImC2CMsgRecordMongo.class)))
                .thenReturn(Arrays.asList(msg("998", t - 1), msg("997", t - 2)));

        ChatHistoryResponseDTO resp = service.queryChatHistory(dto(true, true));

        assertEquals(3, resp.getMessages().size());
        assertEquals(ANCHOR_MSG_ID, resp.getMessages().get(0).getMsgId());
        assertEquals("998", resp.getMessages().get(1).getMsgId());
        assertEquals("997", resp.getMessages().get(2).getMsgId());
        assertEquals(3, resp.getCurrentPageSize());
    }

    @Test
    void anchorBelowStartWatermarkNotIncluded() {
        long t = 1_700_000_000_000L;
        when(mongoRepository.findById(DOC_ID)).thenReturn(Optional.of(msg(ANCHOR_MSG_ID, t)));
        // 清空水位已由 controller 折算进 startTime：窗口内的分页结果为空
        when(mongoTemplate.find(any(Query.class), eq(ImC2CMsgRecordMongo.class)))
                .thenReturn(Collections.emptyList());

        ChatHistoryQueryDTO queryDTO = dto(true, true);
        queryDTO.setStartTime(t + 1);
        ChatHistoryResponseDTO resp = service.queryChatHistory(queryDTO);

        assertEquals(0, resp.getMessages().size());
    }

    @Test
    void anchorAppendedToTailOfForwardPage() {
        long t = 1_700_000_000_000L;
        when(mongoRepository.findById(DOC_ID)).thenReturn(Optional.of(msg(ANCHOR_MSG_ID, t)));
        when(mongoTemplate.find(any(Query.class), eq(ImC2CMsgRecordMongo.class)))
                .thenReturn(Arrays.asList(msg("1000", t + 1), msg("1001", t + 2)));

        ChatHistoryResponseDTO resp = service.queryChatHistory(dto(false, true));

        List<ChatHistoryResponseDTO.ChatMessageVO> messages = resp.getMessages();
        assertEquals(3, messages.size());
        assertEquals("1000", messages.get(0).getMsgId());
        assertEquals("1001", messages.get(1).getMsgId());
        assertEquals(ANCHOR_MSG_ID, messages.get(2).getMsgId());
    }

    @Test
    void anchorDoesNotPolluteNextPageCursor() {
        long t = 1_700_000_000_000L;
        when(mongoRepository.findById(DOC_ID)).thenReturn(Optional.of(msg(ANCHOR_MSG_ID, t)));
        // pageSize+1 条触发 hasMore，服务端截断为 pageSize 条
        when(mongoTemplate.find(any(Query.class), eq(ImC2CMsgRecordMongo.class)))
                .thenReturn(Arrays.asList(msg("998", t - 1), msg("997", t - 2), msg("996", t - 3)));

        ChatHistoryQueryDTO queryDTO = dto(true, true);
        queryDTO.setPageSize(2);
        ChatHistoryResponseDTO resp = service.queryChatHistory(queryDTO);

        assertEquals(3, resp.getMessages().size());
        assertEquals(ANCHOR_MSG_ID, resp.getMessages().get(0).getMsgId());
        // 游标必须是本页最旧一条（997），绝不是锚点
        assertEquals("997", resp.getNextLastMsgId());
        assertNotEquals(ANCHOR_MSG_ID, resp.getNextLastMsgId());
    }
}
