package com.xzll.client.ch09;

import com.google.protobuf.ByteString;
import com.xzll.grpc.C2CMsgPush;
import com.xzll.grpc.C2CSendReq;
import com.xzll.grpc.ImProtoRequest;
import com.xzll.grpc.ImProtoResponse;
import com.xzll.grpc.MsgType;
import io.netty.bootstrap.Bootstrap;
import io.netty.buffer.ByteBuf;
import io.netty.buffer.Unpooled;
import io.netty.channel.Channel;
import io.netty.channel.ChannelHandlerContext;
import io.netty.channel.ChannelInitializer;
import io.netty.channel.EventLoopGroup;
import io.netty.channel.SimpleChannelInboundHandler;
import io.netty.channel.nio.NioEventLoopGroup;
import io.netty.channel.socket.SocketChannel;
import io.netty.channel.socket.nio.NioSocketChannel;
import io.netty.handler.codec.http.DefaultHttpHeaders;
import io.netty.handler.codec.http.HttpClientCodec;
import io.netty.handler.codec.http.HttpObjectAggregator;
import io.netty.handler.codec.http.websocketx.BinaryWebSocketFrame;
import io.netty.handler.codec.http.websocketx.CloseWebSocketFrame;
import io.netty.handler.codec.http.websocketx.WebSocketClientProtocolHandler;
import io.netty.handler.codec.http.websocketx.WebSocketFrame;
import io.netty.handler.codec.http.websocketx.WebSocketVersion;
import io.netty.handler.timeout.IdleStateHandler;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.Base64;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * 第9章实验环境——无头 IM 协议客户端。
 *
 * 为什么需要它：仓库里现成的 WS 客户端要么是交互式（读 stdin），要么整段被注释掉，
 * 而第9章 CH09-02 的"正常消息链路"必须先有一条真实消息落库，后续的对象级越权负例
 * 才有对照（正文明确要求"空数据不能解释为安全检查通过"）。Flutter App 因实验机与
 * 真机不在同一网络而不参与，因此用这个脚本替代。
 *
 * 协议（读 im-connect 源码确认，不是猜的）：
 *   连接   ws://host:port/websocket?userId=&lt;uid&gt;，握手头带 token / uid
 *   上行   BinaryWebSocketFrame，内容为裸 ImProtoRequest 字节（无长度前缀）
 *          —— WebSocketServerHandler:444 直接 ImProtoRequest.parseFrom(bytes)
 *   下行   BinaryWebSocketFrame，内容为裸 ImProtoResponse 字节
 *          —— MsgHandlerCommonAbstract.sendProtoMsg:114 直接 wrap protoBytes
 *
 * 用法：
 *   listen 模式（扮演收件方，持续打印收到的消息）
 *     java -cp ... Ch09HeadlessClient --host H --port P --user U --password W listen
 *   send 模式（扮演发送方，发一条并等 ACK）
 *     java -cp ... Ch09HeadlessClient --host H --port P --user U --password W \
 *          send --to &lt;收件人uid&gt; --text &lt;消息内容&gt; [--wait 15]
 */
public class Ch09HeadlessClient {

    private static final Pattern ID_IN_JWT = Pattern.compile("\"id\"\\s*:\\s*(\\d+)");

    public static void main(String[] args) {
        int exit = 0;
        try {
            run(args);
        } catch (Throwable t) {
            // 必须显式打印：脚本化调用时 JVM 被强杀/强制退出会吞掉堆栈，
            // 只剩"没输出"这种无从下手的现象。
            t.printStackTrace(System.err);
            exit = 1;
        } finally {
            // Netty 的 EventLoop 与 HttpClient 的 selector 都是非守护线程，
            // 不显式退出的话主流程结束后 JVM 会一直挂着，脚本化调用会卡死。
            System.out.println("DONE");
            System.out.flush();
            System.exit(exit);
        }
    }

    private static void run(String[] args) throws Exception {
        String host = "127.0.0.1", port = "8090", user = null, password = null;
        String mode = null, to = null, text = null;
        int waitSec = 15;

        for (int i = 0; i < args.length; i++) {
            switch (args[i]) {
                case "--host":     host = args[++i]; break;
                case "--port":     port = args[++i]; break;
                case "--user":     user = args[++i]; break;
                case "--password": password = args[++i]; break;
                case "--to":       to = args[++i]; break;
                case "--text":     text = args[++i]; break;
                case "--wait":     waitSec = Integer.parseInt(args[++i]); break;
                case "listen": case "send": mode = args[i]; break;
                default:
                    System.err.println("未知参数: " + args[i]);
                    System.exit(2);
            }
        }
        if (user == null || password == null || mode == null) {
            System.err.println("必填：--user --password 以及 listen|send");
            System.exit(2);
        }

        // ---------- 1. HTTP 登录，拿 token 与 userId ----------
        String token = login(host, port, user, password);
        long uid = uidFromToken(token);
        System.out.println("LOGIN_OK user=" + user + " uid=" + uid);
        System.out.flush();

        // ---------- 2. 建立 WebSocket ----------
        EventLoopGroup group = new NioEventLoopGroup(1);
        try {
            final CountDownLatch closed = new CountDownLatch(1);
            final Channel[] holder = new Channel[1];
            final long myUid = uid;

            URI uri = new URI("ws://" + host + ":" + port + "/websocket?userId=" + uid);
            DefaultHttpHeaders headers = new DefaultHttpHeaders();
            headers.set("token", token);
            headers.set("uid", String.valueOf(uid));

            // 用 Netty 标准的 WebSocketClientProtocolHandler，而不是手工 handshaker。
            // 手工方式需要自己在握手完成后把 HttpObjectAggregator 换成 WebSocket 帧编解码器，
            // 漏掉这一步的表现是：发 BinaryWebSocketFrame 时抛
            //   EncoderException: unexpected message type: PooledUnsafeDirectByteBuf
            //   at HttpObjectEncoder.write
            // 因为帧落到了 HTTP 编码器手里。交给协议处理器就不会漏。
            final CountDownLatch handshakeOk = new CountDownLatch(1);

            Bootstrap b = new Bootstrap();
            b.group(group)
             .channel(NioSocketChannel.class)
             .handler(new ChannelInitializer<SocketChannel>() {
                 @Override
                 protected void initChannel(SocketChannel ch) {
                     ch.pipeline()
                       .addLast(new HttpClientCodec())
                       .addLast(new HttpObjectAggregator(65536))
                       .addLast(new IdleStateHandler(0, 0, 120))
                       .addLast(new WebSocketClientProtocolHandler(
                               uri, WebSocketVersion.V13, null, false, headers, 65536, true))
                       .addLast(new ClientHandler(myUid, closed, handshakeOk));
                 }
             });

            Channel channel = b.connect(host, Integer.parseInt(port)).sync().channel();
            holder[0] = channel;

            if (!handshakeOk.await(20, TimeUnit.SECONDS)) {
                throw new IllegalStateException("WebSocket 握手超时（20s）");
            }
            System.out.println("WS_CONNECTED");
            System.out.flush();

            // ---------- 3. 按模式工作 ----------
            if ("send".equals(mode)) {
                if (to == null || text == null) {
                    System.err.println("send 模式需要 --to 与 --text");
                    System.exit(2);
                }
                byte[] clientMsgId = uuidBytes();
                C2CSendReq req = C2CSendReq.newBuilder()
                        .setClientMsgId(ByteString.copyFrom(clientMsgId))
                        .setMsgId(0L)                       // 由服务端分配雪花 ID
                        .setFrom(uid)
                        .setTo(Long.parseLong(to))
                        .setFormat(1)                       // 1=文本
                        .setContent(text)
                        .setTime(System.currentTimeMillis())
                        .build();

                ImProtoRequest envelope = ImProtoRequest.newBuilder()
                        .setType(MsgType.C2C_SEND)
                        .setPayload(req.toByteString())
                        .build();

                channel.writeAndFlush(new BinaryWebSocketFrame(
                        Unpooled.wrappedBuffer(envelope.toByteArray()))).sync();
                System.out.println("SENT clientMsgId=" + toHex(clientMsgId) + " to=" + to
                        + " text=" + text);
                System.out.flush();
            }

            // 等超时或被服务端断开
            closed.await(waitSec, TimeUnit.SECONDS);
            channel.close();
        } finally {
            group.shutdownGracefully();
        }
    }

    /** 把收到的每条下行消息打成一行 JSON，便于 shell/grep 消费。 */
    static class ClientHandler extends SimpleChannelInboundHandler<WebSocketFrame> {
        private final long myUid;
        private final CountDownLatch closed;
        private final CountDownLatch handshakeOk;

        ClientHandler(long uid, CountDownLatch closed, CountDownLatch handshakeOk) {
            this.myUid = uid; this.closed = closed; this.handshakeOk = handshakeOk;
        }

        @Override
        public void userEventTriggered(ChannelHandlerContext ctx, Object evt) throws Exception {
            if (evt == WebSocketClientProtocolHandler.ClientHandshakeStateEvent.HANDSHAKE_COMPLETE) {
                handshakeOk.countDown();
                return;
            }
            super.userEventTriggered(ctx, evt);
        }

        @Override
        public void exceptionCaught(ChannelHandlerContext ctx, Throwable cause) {
            System.err.println("WS_ERROR " + cause);
            cause.printStackTrace(System.err);
            closed.countDown();
            ctx.close();
        }

        @Override
        protected void channelRead0(ChannelHandlerContext ctx, WebSocketFrame frame) {
            if (frame instanceof CloseWebSocketFrame) {
                System.out.println("WS_CLOSED_BY_SERVER");
                System.out.flush();
                closed.countDown();
                return;
            }
            if (!(frame instanceof BinaryWebSocketFrame)) {
                return;
            }
            ByteBuf content = frame.content();
            byte[] bytes = new byte[content.readableBytes()];
            content.getBytes(content.readerIndex(), bytes);
            try {
                ImProtoResponse resp = ImProtoResponse.parseFrom(bytes);
                System.out.println(render(resp));
                System.out.flush();
            } catch (Exception e) {
                System.out.println("{\"type\":\"PARSE_ERROR\",\"bytes\":" + bytes.length
                        + ",\"err\":\"" + e.getMessage() + "\"}");
                System.out.flush();
            }
        }

        private String render(ImProtoResponse resp) {
            StringBuilder sb = new StringBuilder(128);
            sb.append("{\"type\":\"").append(resp.getType()).append('"');
            sb.append(",\"code\":").append(resp.getCode());
            if (!resp.getMsg().isEmpty()) {
                sb.append(",\"msg\":\"").append(esc(resp.getMsg())).append('"');
            }
            try {
                if (resp.getType() == MsgType.C2C_MSG_PUSH) {
                    C2CMsgPush p = C2CMsgPush.parseFrom(resp.getPayload());
                    sb.append(",\"msgId\":").append(p.getMsgId())
                      .append(",\"from\":").append(p.getFrom())
                      .append(",\"to\":").append(p.getTo())
                      .append(",\"content\":\"").append(esc(p.getContent())).append('"')
                      .append(",\"time\":").append(p.getTime());
                }
            } catch (Exception ignore) {
                // 载荷不是 C2CMsgPush 就只输出信封
            }
            sb.append(",\"self\":").append(myUid).append('}');
            return sb.toString();
        }
    }

    // ---------------------------------------------------------------- 工具

    private static String login(String host, String port, String user, String pwd) throws Exception {
        String body = "username=" + enc(user) + "&password=" + enc(pwd) + "&device_type=1";
        HttpRequest req = HttpRequest.newBuilder()
                .uri(URI.create("http://" + host + ":" + port + "/im-auth/oauth/token"))
                .header("Content-Type", "application/x-www-form-urlencoded")
                .timeout(Duration.ofSeconds(20))
                .POST(HttpRequest.BodyPublishers.ofString(body))
                .build();
        HttpResponse<String> resp = HttpClient.newHttpClient()
                .send(req, HttpResponse.BodyHandlers.ofString());
        String json = resp.body();
        Matcher m = Pattern.compile("\"token\"\\s*:\\s*\"([^\"]+)\"").matcher(json);
        if (!m.find()) {
            throw new IllegalStateException("登录失败，响应：" + json);
        }
        return m.group(1);
    }

    /** userId 直接从 JWT 载荷里取（payload 段就是登录后服务端认定的身份）。 */
    private static long uidFromToken(String jwt) {
        String[] parts = jwt.split("\\.");
        if (parts.length < 2) throw new IllegalArgumentException("JWT 格式异常");
        String payload = new String(Base64.getUrlDecoder().decode(pad(parts[1])), StandardCharsets.UTF_8);
        Matcher m = ID_IN_JWT.matcher(payload);
        if (!m.find()) throw new IllegalStateException("JWT 里没有 id：" + payload);
        return Long.parseLong(m.group(1));
    }

    private static String pad(String s) {
        int r = s.length() % 4;
        return r == 0 ? s : s + "====".substring(r);
    }

    private static byte[] uuidBytes() {
        UUID u = UUID.randomUUID();
        ByteString bs = ByteString.copyFrom(
                java.nio.ByteBuffer.allocate(16)
                        .putLong(u.getMostSignificantBits())
                        .putLong(u.getLeastSignificantBits())
                        .array());
        return bs.toByteArray();
    }

    private static String toHex(byte[] b) {
        StringBuilder sb = new StringBuilder(b.length * 2);
        for (byte x : b) sb.append(String.format("%02x", x));
        return sb.toString();
    }

    private static String enc(String s) {
        return java.net.URLEncoder.encode(s, StandardCharsets.UTF_8);
    }

    private static String esc(String s) {
        return s.replace("\\", "\\\\").replace("\"", "\\\"")
                .replace("\n", "\\n").replace("\r", "\\r");
    }
}
