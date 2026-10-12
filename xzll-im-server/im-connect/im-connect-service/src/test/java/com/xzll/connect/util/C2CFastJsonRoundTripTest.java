package com.xzll.connect.util;

import cn.hutool.json.JSONUtil;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.connect.service.dto.C2CMsgRetryEvent;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;

/**
 * ch08压力(2026-09-14)：FastJson 手写序列化与 hutool 反射序列化的读取等价性锁定。
 * 语义：任意 dto 的 FastJson 输出，经 JSONUtil.toBean 反序列化后与原对象逐字段一致；
 * 且与 hutool 自身输出解析出的 JSONObject 相等（防止漏字段/多字段）。
 */
class C2CFastJsonRoundTripTest {

    private C2CSendMsgAO fullDto() {
        C2CSendMsgAO dto = new C2CSendMsgAO();
        dto.setMsgId("2099123456789012345");
        dto.setUrl("http://x/y");
        dto.setMsgCreateTime(1789320000123L);
        dto.setChatId("100-1-151394700001-151394700002");
        dto.setReplyToMsgId("2099123456789012344");
        dto.setReplyToContent("引用内容");
        dto.setReplyToUserId("151394700001");
        dto.setReplyToNickname("昵称\"引号\"");
        dto.setClientMsgId("cmid-1");
        dto.setFromUserId("151394700001");
        dto.setToUserId("151394700002");
        dto.setMsgFormat(1);
        dto.setMsgContent("hello\nworld\\path\"quote\"\t中文✓");
        dto.setFirstUserName("甲");
        dto.setFirstUserType(1);
        dto.setSecondUserName("乙");
        dto.setSecondUserType(2);
        dto.setRetryMsgFlag(0);
        return dto;
    }

    @Test
    void fastJsonShouldRoundTripThroughHutoolReader() {
        C2CSendMsgAO src = fullDto();
        C2CSendMsgAO back = JSONUtil.toBean(FastJson.c2cSendMsgAo(src), C2CSendMsgAO.class);
        assertEquals(src.getMsgId(), back.getMsgId());
        assertEquals(src.getChatId(), back.getChatId());
        assertEquals(src.getMsgCreateTime(), back.getMsgCreateTime());
        assertEquals(src.getClientMsgId(), back.getClientMsgId());
        assertEquals(src.getFromUserId(), back.getFromUserId());
        assertEquals(src.getToUserId(), back.getToUserId());
        assertEquals(src.getMsgFormat(), back.getMsgFormat());
        assertEquals(src.getMsgContent(), back.getMsgContent());
        assertEquals(src.getFirstUserName(), back.getFirstUserName());
        assertEquals(src.getFirstUserType(), back.getFirstUserType());
        assertEquals(src.getSecondUserType(), back.getSecondUserType());
        assertEquals(src.getRetryMsgFlag(), back.getRetryMsgFlag());
        assertEquals(src.getReplyToContent(), back.getReplyToContent());
        assertEquals(src.getReplyToNickname(), back.getReplyToNickname());
    }

    @Test
    void fastJsonShouldMatchHutoolOutputFieldSet() {
        C2CSendMsgAO src = fullDto();
        // 与 hutool 自身输出解析结果做集合级等价（防漏字段/多字段/错名）
        assertEquals(JSONUtil.parseObj(JSONUtil.toJsonStr(src)), JSONUtil.parseObj(FastJson.c2cSendMsgAo(src)));
    }

    @Test
    void nullFieldsShouldBeOmittedLikeHutool() {
        C2CSendMsgAO src = new C2CSendMsgAO();
        src.setMsgId("1");
        src.setMsgContent("only content");
        assertEquals(JSONUtil.parseObj(JSONUtil.toJsonStr(src)), JSONUtil.parseObj(FastJson.c2cSendMsgAo(src)));
        C2CSendMsgAO back = JSONUtil.toBean(FastJson.c2cSendMsgAo(src), C2CSendMsgAO.class);
        assertEquals("1", back.getMsgId());
        assertEquals("only content", back.getMsgContent());
        assertEquals(null, back.getFromUserId());
    }

    @Test
    void clusterEventWrapShouldRoundTrip() {
        C2CSendMsgAO src = fullDto();
        String wire = FastJson.clusterEventWrap(10, FastJson.c2cSendMsgAo(src));
        var event = JSONUtil.toBean(wire, com.xzll.common.rocketmq.ClusterEvent.class);
        assertNotNull(event);
        assertEquals(Integer.valueOf(10), event.getClusterEventType());
        C2CSendMsgAO back = JSONUtil.toBean(event.getData(), C2CSendMsgAO.class);
        assertEquals(src.getMsgContent(), back.getMsgContent());
        assertEquals(src.getChatId(), back.getChatId());
    }

    @Test
    void retryEventShouldRoundTripThroughHutoolReader() {
        C2CMsgRetryEvent e = new C2CMsgRetryEvent();
        e.setClientMsgId("cmid-9");
        e.setMsgId("2099");
        e.setFromUserId("1");
        e.setToUserId("2");
        e.setChatId("100-1-1-2");
        e.setRetryCount(1);
        e.setMsgContent("内容\"x\"\n第二行");
        e.setMsgFormat(1);
        e.setMsgCreateTime(1789320000456L);
        e.setCreateTime("2026-09-14 03:00:00");
        assertEquals(JSONUtil.parseObj(JSONUtil.toJsonStr(e)), JSONUtil.parseObj(FastJson.c2cRetryEvent(e)));
        C2CMsgRetryEvent back = JSONUtil.toBean(FastJson.c2cRetryEvent(e), C2CMsgRetryEvent.class);
        assertEquals(e.getMsgContent(), back.getMsgContent());
        assertEquals(e.getRetryCount(), back.getRetryCount());
        assertEquals(e.getMsgCreateTime(), back.getMsgCreateTime());
    }
}
