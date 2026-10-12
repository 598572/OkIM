package com.xzll.connect.strategy.impl.c2c;

import com.google.protobuf.ByteString;
import com.xzll.common.util.ProtoConverterUtil;
import com.xzll.connect.cluster.provider.ClientAckBatchCollector;
import com.xzll.connect.service.C2CMsgRetryService;
import com.xzll.grpc.C2CAckReq;
import com.xzll.grpc.ImProtoRequest;
import com.xzll.grpc.MsgType;
import io.netty.channel.ChannelHandlerContext;
import org.junit.jupiter.api.Test;
import org.mockito.InOrder;

import java.util.UUID;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.doReturn;
import static org.mockito.Mockito.inOrder;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;

/**
 * ch08修复（dack删除顺序铁律）单测：重试条目删除必须无条件先行，
 * 缓冲满（offer=false）不得跳过删除——否则条目到期被扫描器重推，产生重复投递风暴。
 */
class ClientReceivedMsgAckProtoStrategyDackOrderingTest {

    private static final long MSG_ID = 2097847220483518832L;

    private ImProtoRequest dackRequest() {
        C2CAckReq ack = C2CAckReq.newBuilder()
                .setClientMsgId(com.xzll.common.util.ProtoConverterUtil.uuidStringToBytes(UUID.randomUUID().toString()))
                .setMsgId(MSG_ID)
                .setFrom(151394720775L)
                .setTo(151394720774L)
                .setStatus(3)
                .build();
        return ImProtoRequest.newBuilder()
                .setType(MsgType.C2C_ACK)
                .setPayload(ByteString.copyFrom(ack.toByteArray()))
                .build();
    }

    private ClientReceivedMsgAckProtoStrategyImpl newStrategy(ClientAckBatchCollector collector,
                                                              C2CMsgRetryService retryService) throws Exception {
        ClientReceivedMsgAckProtoStrategyImpl strategy = new ClientReceivedMsgAckProtoStrategyImpl();
        var collectorField = ClientReceivedMsgAckProtoStrategyImpl.class.getDeclaredField("clientAckBatchCollector");
        collectorField.setAccessible(true);
        collectorField.set(strategy, collector);
        var retryField = ClientReceivedMsgAckProtoStrategyImpl.class.getDeclaredField("c2CMsgRetryService");
        retryField.setAccessible(true);
        retryField.set(strategy, retryService);
        var providerField = ClientReceivedMsgAckProtoStrategyImpl.class.getDeclaredField("c2CMsgProvider");
        providerField.setAccessible(true);
        providerField.set(strategy, mock(com.xzll.connect.cluster.provider.C2CMsgProvider.class));
        return strategy;
    }

    @Test
    void removalMustHappenBeforeOfferEvenWhenBufferAccepted() throws Exception {
        ClientAckBatchCollector collector = mock(ClientAckBatchCollector.class);
        C2CMsgRetryService retryService = mock(C2CMsgRetryService.class);
        doReturn(true).when(collector).offer(any());
        ClientReceivedMsgAckProtoStrategyImpl strategy = newStrategy(collector, retryService);

        strategy.exchange(null, dackRequest());

        String expectedKey = ProtoConverterUtil.longToSnowflakeString(MSG_ID);
        InOrder order = inOrder(retryService, collector);
        order.verify(retryService).removeFromRetryQueue(expectedKey);
        order.verify(collector).offer(any());
    }

    @Test
    void bufferFullMustNotSkipRetryQueueRemoval() throws Exception {
        ClientAckBatchCollector collector = mock(ClientAckBatchCollector.class);
        C2CMsgRetryService retryService = mock(C2CMsgRetryService.class);
        doReturn(false).when(collector).offer(any());
        ClientReceivedMsgAckProtoStrategyImpl strategy = newStrategy(collector, retryService);

        strategy.exchange(null, dackRequest());

        // 核心回归点：缓冲满只丢业务侧回执，重试条目删除必须照常执行
        verify(retryService).removeFromRetryQueue(ProtoConverterUtil.longToSnowflakeString(MSG_ID));
    }
}
