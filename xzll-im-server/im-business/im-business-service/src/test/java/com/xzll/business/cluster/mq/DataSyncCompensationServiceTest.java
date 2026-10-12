package com.xzll.business.cluster.mq;

import com.xzll.business.entity.mongo.DataSyncDeadLetter;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.mockito.junit.jupiter.MockitoSettings;
import org.mockito.quality.Strictness;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Query;
import org.springframework.data.mongodb.core.query.Update;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.Date;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * ch08批B4(R13)：补偿状态机——幂等 upsert、指数退避、超限 DEAD、markSent 不动 retryCount。
 */
@ExtendWith(MockitoExtension.class)
@MockitoSettings(strictness = Strictness.LENIENT)
class DataSyncCompensationServiceTest {

    @Mock
    private MongoTemplate mongoTemplate;

    @InjectMocks
    private DataSyncCompensationService service;

    @BeforeEach
    void setUp() {
        ReflectionTestUtils.setField(service, "maxRetries", 2);
        ReflectionTestUtils.setField(service, "baseBackoffMs", 1000L);
        ReflectionTestUtils.setField(service, "maxBackoffMs", 10000L);
    }

    @Test
    void recordFailure_firstTime_pendsWithBackoff() {
        when(mongoTemplate.findOne(any(Query.class), eq(DataSyncDeadLetter.class))).thenReturn(null);

        service.recordFailure("e1", 50, "topic-x", "chat1", "{}", "boom");

        ArgumentCaptor<DataSyncDeadLetter> captor = ArgumentCaptor.forClass(DataSyncDeadLetter.class);
        verify(mongoTemplate).insert(captor.capture());
        DataSyncDeadLetter dl = captor.getValue();
        assertEquals("e1", dl.getEventId());
        assertEquals(1, dl.getRetryCount());
        assertEquals(DataSyncCompensationService.STATUS_PENDING, dl.getStatus());
        assertTrue(dl.getNextRetryAt().getTime() >= System.currentTimeMillis() + 900,
            "首次退避 ≈ baseBackoffMs(1s)");
    }

    @Test
    void recordFailure_increment_updatesCountAndBackoff() {
        DataSyncDeadLetter existing = new DataSyncDeadLetter();
        existing.setEventId("e1");
        existing.setRetryCount(1);
        when(mongoTemplate.findOne(any(Query.class), eq(DataSyncDeadLetter.class))).thenReturn(existing);

        service.recordFailure("e1", 50, "topic-x", "chat1", "{}", "boom2");

        ArgumentCaptor<Update> captor = ArgumentCaptor.forClass(Update.class);
        verify(mongoTemplate).updateFirst(any(Query.class), captor.capture(), eq(DataSyncDeadLetter.class));
        String json = captor.getValue().getUpdateObject().toJson().replaceAll("\\s", "");
        assertTrue(json.contains("\"retryCount\":2"), json);
        assertTrue(json.contains("PENDING"), json);
    }

    @Test
    void recordFailure_overMaxRetries_marksDead() {
        DataSyncDeadLetter existing = new DataSyncDeadLetter();
        existing.setEventId("e1");
        existing.setRetryCount(2); // maxRetries=2，本次失败后 =3 > 2 → DEAD
        when(mongoTemplate.findOne(any(Query.class), eq(DataSyncDeadLetter.class))).thenReturn(existing);

        service.recordFailure("e1", 50, "topic-x", "chat1", "{}", "boom3");

        ArgumentCaptor<Update> captor = ArgumentCaptor.forClass(Update.class);
        verify(mongoTemplate).updateFirst(any(Query.class), captor.capture(), eq(DataSyncDeadLetter.class));
        String json = captor.getValue().getUpdateObject().toJson();
        assertTrue(json.contains("DEAD"), "超限置 DEAD: " + json);
    }

    @Test
    void recordFailure_mongoDown_failsSafe_noThrow() {
        when(mongoTemplate.findOne(any(Query.class), eq(DataSyncDeadLetter.class)))
            .thenThrow(new RuntimeException("mongo down"));

        // 防连坐：不得向 MQ 回调线程抛出
        org.junit.jupiter.api.Assertions.assertDoesNotThrow(() ->
            service.recordFailure("e1", 50, "topic-x", "chat1", "{}", "boom"));
    }

    @Test
    void findDuePending_delegatesToMongo() {
        service.findDuePending(new Date(), 100);
        verify(mongoTemplate).find(any(Query.class), eq(DataSyncDeadLetter.class));
    }
}
