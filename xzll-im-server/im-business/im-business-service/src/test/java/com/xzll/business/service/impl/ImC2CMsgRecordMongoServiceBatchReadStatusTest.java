package com.xzll.business.service.impl;

import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import org.bson.Document;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Query;
import org.springframework.data.mongodb.core.query.Update;

import com.mongodb.client.result.UpdateResult;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * fix-c2c-read-flaky：水位线批量已读必须按 msgId 数值比较。
 *
 * 背景：Mongo 中 C2C 消息 msgId 为 String（雪花ID），修复前 query 用
 * `.and("msgId").lte(Long)`，BSON 类型序（Number < String）导致 String<=Long 恒 false，
 * 批量已读永远更新 0 行 → 重进会话历史恒为未读。
 * 修复后用 $expr + $convert 把字段转 long 数值比较。
 */
@ExtendWith(MockitoExtension.class)
class ImC2CMsgRecordMongoServiceBatchReadStatusTest {

    @Mock
    private MongoTemplate mongoTemplate;

    @InjectMocks
    private ImC2CMsgRecordMongoServiceImpl service;

    @Test
    void batchUpdateReadStatus_comparesStringMsgIdNumericallyViaExpr() {
        UpdateResult ur = org.mockito.Mockito.mock(UpdateResult.class);
        when(ur.getModifiedCount()).thenReturn(3L);
        when(mongoTemplate.updateMulti(any(Query.class), any(Update.class),
                eq(ImC2CMsgRecordMongo.class)))
                .thenReturn(ur);

        long updated = service.batchUpdateReadStatus("100-1-1001-1002", "10");
        assertEquals(3, updated);

        ArgumentCaptor<Query> qCaptor = ArgumentCaptor.forClass(Query.class);
        verify(mongoTemplate).updateMulti(qCaptor.capture(), any(Update.class),
                eq(ImC2CMsgRecordMongo.class));

        Document q = qCaptor.getValue().getQueryObject();
        // 分片键 chatId 保留（确保路由到正确分片）
        assertEquals("100-1-1001-1002", q.getString("chatId"));
        // 未读过滤保留：msgStatus < 4（1/2/3）
        assertEquals(new Document("$lt", 4), q.get("msgStatus"));

        // 关键断言：msgId 比较走 $expr，字段侧 $convert 转 long 后数值比较
        Document expr = (Document) q.get("$expr");
        assertNotNull(expr, "修复要求 msgId 用 $expr 数值比较，而非直接 lte(Long)");
        List<?> operands = (List<?>) expr.get("$lte");
        assertNotNull(operands);
        assertEquals(2, operands.size());
        Document convert = (Document) operands.get(0);
        Document convertSpec = (Document) convert.get("$convert");
        assertEquals("$msgId", convertSpec.getString("input"));
        assertEquals("long", convertSpec.getString("to"));
        // onError/onNull 必须为 Long.MAX_VALUE：BSON 类型序 Null 排在 Numbers 之前，
        // 若为 null 则 null<=水位线 求值为 true，会把非数值/缺失 msgId 的脏数据误标已读。
        assertEquals(Long.MAX_VALUE, convertSpec.get("onError"));
        assertEquals(Long.MAX_VALUE, convertSpec.get("onNull"));
        // 比较上界 = 水位线 lastReadMsgId 数值化
        assertEquals(Long.valueOf(10L), operands.get(1));
    }

    @Test
    void batchUpdateReadStatus_blankChatId_returnsZeroWithoutQuery() {
        long updated = service.batchUpdateReadStatus("  ", "10");
        assertEquals(0, updated);
        verify(mongoTemplate, org.mockito.Mockito.never())
                .updateMulti(any(), any(), eq(ImC2CMsgRecordMongo.class));
    }

    @Test
    void batchUpdateReadStatus_blankWatermark_returnsZeroWithoutQuery() {
        long updated = service.batchUpdateReadStatus("100-1-1001-1002", "");
        assertEquals(0, updated);
        verify(mongoTemplate, org.mockito.Mockito.never())
                .updateMulti(any(), any(), eq(ImC2CMsgRecordMongo.class));
    }

    @Test
    void batchUpdateReadStatus_setsMsgStatusRead() {
        UpdateResult ur = org.mockito.Mockito.mock(UpdateResult.class);
        when(ur.getModifiedCount()).thenReturn(2L);
        when(mongoTemplate.updateMulti(any(Query.class), any(Update.class),
                eq(ImC2CMsgRecordMongo.class)))
                .thenReturn(ur);

        service.batchUpdateReadStatus("100-1-1001-1002", "5");

        // 更新值：命中的消息置 msgStatus=4（已读）
        ArgumentCaptor<Update> uCaptor = ArgumentCaptor.forClass(Update.class);
        verify(mongoTemplate).updateMulti(any(Query.class), uCaptor.capture(),
                eq(ImC2CMsgRecordMongo.class));
        Document updateDoc = uCaptor.getValue().getUpdateObject();
        Document set = (Document) updateDoc.get("$set");
        assertNotNull(set, "更新必须包含 $set");
        assertEquals(Integer.valueOf(4), set.get("msgStatus"));
    }
}
