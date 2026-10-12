package com.xzll.business.service.impl;

import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.business.service.C2CSaveResult;
import com.xzll.business.dto.C2CBatchSaveResult;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.mongodb.core.BulkOperations;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Query;

import java.util.Arrays;
import java.util.Collections;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyCollection;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.when;
import static org.mockito.Mockito.verify;

/**
 * ch08 v33 事故回归：saveC2CMsgBatch 曾丢失 ops.execute() 调用——
 * BulkOperations.insert() 仅入内存缓冲，不调用 execute() 则零落库，
 * 且结果仍被标记 INSERTED（15K 压测 495 万条"落库成功"实为假象）。
 * 契约：批量路径必须真正执行 execute()，异常时降级逐条 saveC2CMsg。
 */
@ExtendWith(MockitoExtension.class)
class ImC2CMsgRecordMongoServiceImplTest {

    @Mock
    private MongoTemplate mongoTemplate;
    @Mock
    private RocketMqProducerWrap rocketMqProducerWrap;
    @Mock
    private ChatReadWatermarkService chatReadWatermarkService;
    @Mock
    private BulkOperations bulkOperations;

    @InjectMocks
    private ImC2CMsgRecordMongoServiceImpl service;

    private C2CSendMsgAO dto(int i) {
        C2CSendMsgAO d = new C2CSendMsgAO();
        d.setChatId("100-1-u1-u2");
        d.setMsgId("900719925474099" + i);
        d.setClientMsgId("cmid-" + i);
        d.setFromUserId("u1");
        d.setToUserId("u2");
        d.setMsgFormat(1);
        d.setMsgContent("hello-" + i);
        d.setMsgCreateTime(System.currentTimeMillis());
        return d;
    }

    @BeforeEach
    void stubCommon() {
        when(mongoTemplate.find(any(Query.class), eq(ImC2CMsgRecordMongo.class)))
                .thenReturn(Collections.emptyList());
        when(chatReadWatermarkService.getWatermarks(anyCollection()))
                .thenReturn(Collections.emptyMap());
        when(mongoTemplate.bulkOps(eq(BulkOperations.BulkMode.UNORDERED), eq(ImC2CMsgRecordMongo.class)))
                .thenReturn(bulkOperations);
    }

    @Test
    void batchSaveMustActuallyExecuteBulkWrite() {
        when(bulkOperations.execute())
                .thenReturn(com.mongodb.bulk.BulkWriteResult.unacknowledged());

        C2CBatchSaveResult r = service.saveC2CMsgBatch(Arrays.asList(dto(1), dto(2)));

        // 核心契约：不调用 execute() 就没有网络落库，探针测到的只是内存缓冲
        verify(bulkOperations).execute();
        assertEquals(C2CSaveResult.INSERTED, r.getResults().get(0));
        assertEquals(C2CSaveResult.INSERTED, r.getResults().get(1));
        assertEquals(2, r.getFirstInsertDtos().size());
        assertFalse(r.hasFailed());
    }

    @Test
    void bulkExecuteFailureFallsBackToPerDocSave() {
        when(bulkOperations.execute()).thenThrow(new RuntimeException("mock bulk failure"));
        org.mockito.Mockito.doAnswer(inv -> null)
                .when(mongoTemplate).insert(any(ImC2CMsgRecordMongo.class));

        C2CBatchSaveResult r = service.saveC2CMsgBatch(Arrays.asList(dto(1), dto(2)));

        assertEquals(C2CSaveResult.INSERTED, r.getResults().get(0));
        assertEquals(C2CSaveResult.INSERTED, r.getResults().get(1));
    }
}
