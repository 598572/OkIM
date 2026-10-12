package com.xzll.business.service.impl;

import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.service.C2CSaveResult;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.mockito.junit.jupiter.MockitoSettings;
import org.mockito.quality.Strictness;
import org.springframework.data.mongodb.core.BulkOperations;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Query;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertDoesNotThrow;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

/**
 * ch08压力(2026-09-13 深夜)回归：批量落库的 clientMsgId 幂等预检 $or 查询构建。
 * 病史：orClauses 装 Document 却 toArray(new Criteria[0])——每个多消息批必抛 ArrayStoreException，
 * 静默 RECONSUME×16 全量进 DLQ（r2k-nginx-v5/v6 实测 insert 对账 900 条只入 1 条）。
 * 本测试用多消息批锁定该路径：批查询构建不抛异常、结果为 INSERTED。
 */
@ExtendWith(MockitoExtension.class)
@MockitoSettings(strictness = Strictness.LENIENT)
class C2CBatchSavePrecheckTest {

    @Mock
    private MongoTemplate mongoTemplate;
    @Mock
    private RocketMqProducerWrap rocketMqProducerWrap;
    @Mock
    private BulkOperations bulkOperations;

    private ImC2CMsgRecordMongoServiceImpl service;

    @BeforeEach
    void setUp() {
        service = new ImC2CMsgRecordMongoServiceImpl();
        ReflectionTestUtils.setField(service, "mongoTemplate", mongoTemplate);
        ReflectionTestUtils.setField(service, "rocketMqProducerWrap", rocketMqProducerWrap);
        ReflectionTestUtils.setField(service, "chatReadWatermarkService",
                mock(ChatReadWatermarkService.class));
        when(mongoTemplate.find(any(Query.class), eq(ImC2CMsgRecordMongo.class))).thenReturn(List.of());
        when(mongoTemplate.bulkOps(any(), eq(ImC2CMsgRecordMongo.class))).thenReturn(bulkOperations);
        when(bulkOperations.insert(any(ImC2CMsgRecordMongo.class))).thenReturn(bulkOperations);
        when(bulkOperations.execute()).thenReturn(mock(com.mongodb.bulk.BulkWriteResult.class));
    }

    private C2CSendMsgAO dto(String seq) {
        C2CSendMsgAO ao = new C2CSendMsgAO();
        ao.setClientMsgId("cmid-" + seq);
        ao.setFromUserId("151394700001");
        ao.setToUserId("151394700002");
        ao.setMsgId("20990000000000000" + seq);
        ao.setChatId("100-1-151394700001-151394700002");
        ao.setMsgContent("regression-" + seq);
        ao.setMsgFormat(1);
        ao.setMsgCreateTime(System.currentTimeMillis());
        return ao;
    }

    @Test
    void multiItemBatchShouldBuildDupPrecheckQueryWithoutThrowing() {
        // 多消息批：走到幂等预检（旧代码在此抛 ArrayStoreException）
        assertDoesNotThrow(() -> service.saveC2CMsgBatch(List.of(dto("1"), dto("2"), dto("3"))));
    }

    @Test
    void multiItemBatchShouldMarkAllInsertedWhenNoDuplicates() {
        com.xzll.business.dto.C2CBatchSaveResult result =
                service.saveC2CMsgBatch(List.of(dto("4"), dto("5")));
        assertEquals(2, result.getFirstInsertDtos().size(), "无重复时两条都应是首次插入");
        assertEquals(0, result.getFailedDtos().size());
        for (int i = 0; i < 2; i++) {
            assertEquals(C2CSaveResult.INSERTED, result.getResults().get(i));
        }
    }
}
