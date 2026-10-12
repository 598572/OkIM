package com.xzll.connect.netty.handler;

import com.xzll.common.constant.ProtoResponseCode;
import com.xzll.connect.netty.handler.WebSocketServerHandler;
import com.xzll.grpc.ImProtoRequest;
import com.xzll.grpc.ImProtoResponse;
import com.xzll.grpc.MsgType;
import io.netty.buffer.Unpooled;
import io.netty.channel.embedded.EmbeddedChannel;
import io.netty.handler.codec.http.websocketx.BinaryWebSocketFrame;
import org.junit.jupiter.api.Test;
import org.mockito.Mockito;
import org.springframework.core.task.TaskRejectedException;
import org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor;

import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

/**
 * ch08批B2(R06)：ws-biz 池饱和（Abort 拒绝）时，上行消息必须立即回"服务忙"失败响应，
 * 诚实背压（SDK 可重发），禁止静默丢弃。
 */
class WebSocketServerHandlerBusyRejectTest {

    @Test
    void dispatchRejectedByFullPool_sendsBusyFailureResponse() throws Exception {
        WebSocketServerHandler handler = new WebSocketServerHandler();

        // 业务池 mock：队列指标可用，但 execute 一律拒绝（模拟 Abort 饱和）
        ThreadPoolTaskExecutor executor = mock(ThreadPoolTaskExecutor.class);
        ThreadPoolExecutor raw = mock(ThreadPoolExecutor.class);
        when(executor.getThreadPoolExecutor()).thenReturn(raw);
        Mockito.lenient().when(raw.getQueue()).thenReturn(new LinkedBlockingQueue<>());
        doThrow(new TaskRejectedException("pool saturated"))
            .when(executor).execute(any(Runnable.class));

        org.springframework.test.util.ReflectionTestUtils.setField(handler, "threadPoolTaskExecutor", executor);

        EmbeddedChannel channel = new EmbeddedChannel(handler);
        try {
            ImProtoRequest request = ImProtoRequest.newBuilder()
                .setType(MsgType.C2C_SEND)
                .build();
            channel.writeInbound(new BinaryWebSocketFrame(Unpooled.wrappedBuffer(request.toByteArray())));

            BinaryWebSocketFrame out = channel.readOutbound();
            assertNotNull(out, "被拒消息必须收到失败响应");

            ImProtoResponse resp = ImProtoResponse.parseFrom(
                WebSocketServerHandlerBusyRejectTest.copy(out.content()));
            assertEquals(ProtoResponseCode.FAILURE, resp.getCode(), "响应码必须是 FAILURE（服务忙）");
            assertEquals(MsgType.C2C_SEND, resp.getType(), "响应类型必须回显上行类型");
        } finally {
            channel.finishAndReleaseAll();
        }
    }

    /** EmbeddedChannel readOutbound 返回的 ByteBuf 只能读一次，复制成字节数组便于 parse */
    static byte[] copy(io.netty.buffer.ByteBuf buf) {
        byte[] bytes = new byte[buf.readableBytes()];
        buf.getBytes(buf.readerIndex(), bytes);
        return bytes;
    }
}
