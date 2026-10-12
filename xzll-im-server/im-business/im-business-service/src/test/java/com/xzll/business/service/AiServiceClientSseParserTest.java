package com.xzll.business.service;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.*;

/**
 * R5/SSE：Python 空闲期 ": keepalive" 注释行的解析行为钉测——
 * 注释行不产生事件、不打断后续事件解析；心跳不冒充答案文本。
 */
class AiServiceClientSseParserTest {

    private final AiServiceClient.SseLineParser parser = new AiServiceClient.SseLineParser();

    @Test
    void keepaliveComment_producesNoEvent_andDoesNotBreakFollowingEvent() {
        assertNull(parser.feed(": keepalive"));
        assertNull(parser.feed(""));
        assertNull(parser.feed(": keepalive"));
        assertNull(parser.feed(": keepalive"));

        assertNull(parser.feed("event: status"));
        assertNull(parser.feed("data: {\"status\":\"RUNNING\"}"));
        String[] event = parser.feed("");
        assertNotNull(event, "keepalive 之后的事件必须正常解析");
        assertEquals("status", event[0]);
        assertTrue(event[1].contains("RUNNING"));
    }

    @Test
    void eventAndData_parseCorrectly() {
        assertNull(parser.feed("event: text_delta"));
        assertNull(parser.feed("data: {\"delta\":\"你好\"}"));
        String[] event = parser.feed("");
        assertEquals("text_delta", event[0]);
        assertEquals("{\"delta\":\"你好\"}", event[1]);
    }

    @Test
    void multipleEvents_sequencePreserved() {
        AiServiceClient.SseLineParser p = new AiServiceClient.SseLineParser();
        assertNull(p.feed("event: snapshot"));
        assertNull(p.feed("data: {\"g\":1}"));
        String[] first = p.feed("");
        assertEquals("snapshot", first[0]);
        assertNull(p.feed(": keepalive"));
        assertNull(p.feed("event: result"));
        assertNull(p.feed("data: {\"g\":1,\"result\":{}}"));
        String[] second = p.feed("");
        assertEquals("result", second[0]);
        assertTrue(second[1].contains("result"));
    }

    @Test
    void emptyStream_noEventEmitted() {
        assertNull(parser.feed(""));
        assertNull(parser.feed(""));
        assertNull(parser.feed(": keepalive"));
    }
}
