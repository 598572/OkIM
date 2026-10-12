package com.xzll.console.service.impl;

import co.elastic.clients.elasticsearch.ElasticsearchClient;
import co.elastic.clients.elasticsearch.core.SearchRequest;
import com.xzll.common.exception.XzllBusinessException;
import com.xzll.console.dto.MessageSearchDTO;
import com.xzll.console.entity.es.ImC2CMsgRecordES;
import org.junit.jupiter.api.Test;
import org.springframework.test.util.ReflectionTestUtils;

import java.io.IOException;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

class MessageESQueryServiceImplTest {

    private static final String LEAKY_MESSAGE =
            "Connection refused: https://user:secret%40pw@es-node.internal:9200";

    private MessageESQueryServiceImpl serviceWithFailingClient() throws IOException {
        ElasticsearchClient elasticsearchClient = mock(ElasticsearchClient.class);
        when(elasticsearchClient.search(any(SearchRequest.class), eq(ImC2CMsgRecordES.class)))
                .thenThrow(new IOException(LEAKY_MESSAGE));
        when(elasticsearchClient.search(any(SearchRequest.class), eq(Object.class)))
                .thenThrow(new IOException(LEAKY_MESSAGE));
        MessageESQueryServiceImpl service = new MessageESQueryServiceImpl();
        ReflectionTestUtils.setField(service, "elasticsearchClient", elasticsearchClient);
        return service;
    }

    @Test
    void cursorQueryPropagatesStableBusinessException() throws IOException {
        MessageESQueryServiceImpl service = serviceWithFailingClient();

        XzllBusinessException exception = assertThrows(
                XzllBusinessException.class,
                () -> service.getLatestMessagesByCursor(21, null));

        assertEquals("消息查询失败", exception.getMessage());
        assertFalse(exception.getMessage().contains("es-node"));
    }

    @Test
    void searchFailureThrowsFixedMessageWithoutLeakingConnectionDetails() throws IOException {
        MessageESQueryServiceImpl service = serviceWithFailingClient();
        MessageSearchDTO dto = new MessageSearchDTO();
        dto.setPageNum(1);
        dto.setPageSize(20);

        XzllBusinessException exception = assertThrows(
                XzllBusinessException.class,
                () -> service.search(dto));

        assertEquals("消息查询失败", exception.getMessage());
        assertFalse(exception.getMessage().contains("password"), "不得泄露密码");
        assertFalse(exception.getMessage().contains("es-node"), "不得泄露节点地址");
    }

    @Test
    void statisticsFailureThrowsFixedMessageInsteadOfErrorField() throws IOException {
        MessageESQueryServiceImpl service = serviceWithFailingClient();

        for (ThrownCall call : new ThrownCall[]{
                service::getMessageStatistics,
                () -> service.getUserMessageStatistics("u1"),
                () -> service.getChatMessageStatistics("c1")}) {
            XzllBusinessException exception = assertThrows(
                    XzllBusinessException.class, call::run);
            assertEquals("消息统计失败", exception.getMessage());
            assertFalse(exception.getMessage().contains("9200"), "不得泄露端口/连接信息");
        }
    }

    @Test
    void latestQueryFailureNoLongerFakesEmptySuccess() throws IOException {
        MessageESQueryServiceImpl service = serviceWithFailingClient();

        XzllBusinessException exception = assertThrows(
                XzllBusinessException.class,
                () -> service.getLatestMessages(20));

        assertEquals("消息查询失败", exception.getMessage());
    }

    @FunctionalInterface
    private interface ThrownCall {
        Object run();
    }
}
