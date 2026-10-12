package com.xzll.console.service.impl;

import com.xzll.common.exception.XzllBusinessException;
import com.xzll.console.dto.MessageSearchDTO;
import com.xzll.console.entity.mongo.ImC2CMsgRecordMongo;
import org.junit.jupiter.api.Test;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Query;
import org.springframework.test.util.ReflectionTestUtils;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

class MessageMongoQueryServiceImplTest {

    private static final String LEAKY_MESSAGE =
            "Timeout connecting to mongodb://mongo_user:secret@mongo-node.internal:27017";

    @Test
    void cursorQueryPropagatesStableBusinessException() {
        MongoTemplate mongoTemplate = mock(MongoTemplate.class);
        when(mongoTemplate.find(any(Query.class), eq(ImC2CMsgRecordMongo.class)))
                .thenThrow(new RuntimeException(LEAKY_MESSAGE));
        MessageMongoQueryServiceImpl service = new MessageMongoQueryServiceImpl();
        ReflectionTestUtils.setField(service, "mongoTemplate", mongoTemplate);

        XzllBusinessException exception = assertThrows(
                XzllBusinessException.class,
                () -> service.getLatestMessagesByCursor(21, null));

        assertEquals("消息查询失败", exception.getMessage());
    }

    @Test
    void searchFailureThrowsFixedMessageWithoutLeakingConnectionDetails() {
        MongoTemplate mongoTemplate = mock(MongoTemplate.class);
        when(mongoTemplate.count(any(Query.class), eq(ImC2CMsgRecordMongo.class)))
                .thenThrow(new RuntimeException(LEAKY_MESSAGE));
        MessageMongoQueryServiceImpl service = new MessageMongoQueryServiceImpl();
        ReflectionTestUtils.setField(service, "mongoTemplate", mongoTemplate);
        MessageSearchDTO dto = new MessageSearchDTO();
        dto.setPageNum(1);
        dto.setPageSize(20);

        XzllBusinessException exception = assertThrows(
                XzllBusinessException.class,
                () -> service.search(dto));

        assertEquals("消息查询失败", exception.getMessage());
        assertFalse(exception.getMessage().contains("mongo_user"), "不得泄露账号");
        assertFalse(exception.getMessage().contains("mongo-node"), "不得泄露节点地址");
    }

    @Test
    void statisticsFailureThrowsFixedMessageInsteadOfErrorField() {
        MongoTemplate mongoTemplate = mock(MongoTemplate.class);
        when(mongoTemplate.count(any(Query.class), eq(ImC2CMsgRecordMongo.class)))
                .thenThrow(new RuntimeException(LEAKY_MESSAGE));
        MessageMongoQueryServiceImpl service = new MessageMongoQueryServiceImpl();
        ReflectionTestUtils.setField(service, "mongoTemplate", mongoTemplate);

        for (Runnable call : new Runnable[]{
                service::getMessageStatistics,
                () -> service.getUserMessageStatistics("u1"),
                () -> service.getChatMessageStatistics("c1")}) {
            XzllBusinessException exception = assertThrows(
                    XzllBusinessException.class, call::run);
            assertEquals("消息统计失败", exception.getMessage());
            assertFalse(exception.getMessage().contains("27017"), "不得泄露端口/连接信息");
        }
    }

    @Test
    void latestQueryFailureNoLongerFakesEmptySuccess() {
        MongoTemplate mongoTemplate = mock(MongoTemplate.class);
        when(mongoTemplate.find(any(Query.class), eq(ImC2CMsgRecordMongo.class)))
                .thenThrow(new RuntimeException(LEAKY_MESSAGE));
        MessageMongoQueryServiceImpl service = new MessageMongoQueryServiceImpl();
        ReflectionTestUtils.setField(service, "mongoTemplate", mongoTemplate);

        XzllBusinessException exception = assertThrows(
                XzllBusinessException.class,
                () -> service.getLatestMessages(20));

        assertEquals("消息查询失败", exception.getMessage());
    }
}
