package com.xzll.connect.service.impl;

import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.connect.service.dto.C2CMsgRetryEvent;
import org.junit.jupiter.api.Test;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * v21 内存重试队列单测：登记/删除/认领/再登记/容量/竞态语义。
 * 多实例语义依据见 InMemoryRetryQueue 类注释（持久层兜底 at-least-once）。
 */
class InMemoryRetryQueueTest {

    private C2CMsgRetryEvent event(String msgId) {
        C2CMsgRetryEvent e = new C2CMsgRetryEvent();
        e.setMsgId(msgId);
        e.setToUserId("user-1");
        e.setRetryCount(0);
        return e;
    }

    @Test
    void 到期前不可认领_到期后可认领() {
        InMemoryRetryQueue q = new InMemoryRetryQueue(100);
        long now = System.currentTimeMillis();
        assertTrue(q.offer("m1", event("m1"), new C2CSendMsgAO(), now + 5_000));
        assertTrue(q.claimDue(now + 1_000, 100).isEmpty());
        List<InMemoryRetryQueue.Entry> due = q.claimDue(now + 6_000, 100);
        assertEquals(1, due.size());
        assertEquals("m1", due.get(0).msgId);
        assertEquals(0, q.size());
    }

    @Test
    void dack删除后不可再认领() {
        InMemoryRetryQueue q = new InMemoryRetryQueue(100);
        long now = System.currentTimeMillis();
        q.offer("m1", event("m1"), new C2CSendMsgAO(), now - 1);
        assertNotNull(q.remove("m1"));
        assertNull(q.remove("m1"));
        assertTrue(q.claimDue(now, 100).isEmpty());
    }

    @Test
    void 认领即移除_与dack并发先到先得() {
        InMemoryRetryQueue q = new InMemoryRetryQueue(100);
        long now = System.currentTimeMillis();
        q.offer("m1", event("m1"), new C2CSendMsgAO(), now - 1);
        List<InMemoryRetryQueue.Entry> due = q.claimDue(now, 100);
        assertEquals(1, due.size());
        // 扫描认领后 dack 才到：删除返回 null（条目已不在），不产生幽灵
        assertNull(q.remove("m1"));
    }

    @Test
    void 同msgId重复登记幂等() {
        InMemoryRetryQueue q = new InMemoryRetryQueue(100);
        long now = System.currentTimeMillis();
        assertTrue(q.offer("m1", event("m1"), new C2CSendMsgAO(), now - 1));
        assertTrue(q.offer("m1", event("m1"), new C2CSendMsgAO(), now - 1));
        assertEquals(1, q.size());
        assertEquals(1, q.claimDue(now, 100).size());
    }

    @Test
    void 再登记后按新时间认领() {
        InMemoryRetryQueue q = new InMemoryRetryQueue(100);
        long now = System.currentTimeMillis();
        q.offer("m1", event("m1"), new C2CSendMsgAO(), now - 1);
        InMemoryRetryQueue.Entry e = q.claimDue(now, 100).get(0);
        q.requeue(e, now + 10_000);
        assertEquals(1, q.size());
        assertTrue(q.claimDue(now + 1_000, 100).isEmpty());
        assertEquals(1, q.claimDue(now + 11_000, 100).size());
    }

    @Test
    void 队列满返回false且不占坑() {
        InMemoryRetryQueue q = new InMemoryRetryQueue(2);
        long now = System.currentTimeMillis();
        assertTrue(q.offer("m1", event("m1"), new C2CSendMsgAO(), now));
        assertTrue(q.offer("m2", event("m2"), new C2CSendMsgAO(), now));
        assertFalse(q.offer("m3", event("m3"), new C2CSendMsgAO(), now));
        assertEquals(2, q.size());
        q.remove("m1");
        assertTrue(q.offer("m3", event("m3"), new C2CSendMsgAO(), now));
        assertEquals(2, q.size());
    }

    @Test
    void 认领受limit约束且保序处理() {
        InMemoryRetryQueue q = new InMemoryRetryQueue(100);
        long now = System.currentTimeMillis();
        for (int i = 0; i < 5; i++) {
            q.offer("m" + i, event("m" + i), new C2CSendMsgAO(), now - 1);
        }
        assertEquals(3, q.claimDue(now, 3).size());
        assertEquals(2, q.claimDue(now, 100).size());
        assertEquals(0, q.size());
    }
}
