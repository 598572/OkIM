package com.xzll.connect.strategy.impl.c2c;

import com.google.protobuf.InvalidProtocolBufferException;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.constant.MsgStatusEnum;
import com.xzll.common.constant.ProtoResponseCode;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.pojo.request.C2COffLineMsgAO;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.common.util.ChatIdUtils;
import com.xzll.common.util.NettyAttrUtil;
import com.xzll.common.util.ProtoConverterUtil;
import com.xzll.common.utils.RedissonUtils;
import com.xzll.common.config.GrpcClientConfig;
import com.xzll.common.grpc.SmartGrpcClientManager;
import com.xzll.connect.cluster.provider.C2CMsgProvider;
import com.xzll.connect.netty.channel.LocalChannelManager;
import com.xzll.connect.pojo.dto.ReceiveUserDataDTO;
import com.xzll.connect.pojo.dto.ServerInfoDTO;
import com.xzll.connect.strategy.MsgHandlerCommonAbstract;
import com.xzll.connect.strategy.ProtoMsgHandlerStrategy;
import com.xzll.grpc.C2CSendReq;
import com.xzll.grpc.C2CAckReq;
import com.xzll.grpc.ImProtoRequest;
import com.xzll.grpc.ImProtoResponse;
import com.xzll.grpc.MessageServiceGrpc;
import com.xzll.grpc.MsgType;
import com.xzll.grpc.C2CMsgPush;
import io.netty.buffer.ByteBuf;
import io.netty.buffer.Unpooled;
import io.netty.channel.Channel;
import io.netty.channel.ChannelHandlerContext;
import io.netty.handler.codec.http.websocketx.BinaryWebSocketFrame;
import lombok.extern.slf4j.Slf4j;
import org.apache.commons.lang3.StringUtils;
import org.springframework.context.annotation.Lazy;
import org.springframework.stereotype.Service;

import jakarta.annotation.Resource;
import java.util.Objects;
import com.xzll.common.util.msgId.SnowflakeIdService;
import cn.hutool.extra.spring.SpringUtil;
import com.xzll.connect.netty.heart.HeartBeatHandler;
import com.xzll.connect.netty.heart.NettyServerHeartBeatHandlerImpl;

/**
 * @Author: hzz
 * @Date: 2022/1/14 15:20:10
 * @Description: 单聊消息，Protobuf 处理器
 */
@Slf4j
@Service
public class C2CMsgSendProtoStrategyImpl extends MsgHandlerCommonAbstract implements ProtoMsgHandlerStrategy {

    private static final String TAG = "[Protobuf客户端发送单聊消息]_";

    @Resource
    private RedissonUtils redissonUtils;
    @Lazy
    @Resource
    private C2CMsgProvider c2CMsgProvider;
    // ch08批C：ACK 前移开关（@RefreshScope，nacos 热刷）
    @org.springframework.beans.factory.annotation.Autowired(required = false)
    private com.xzll.connect.config.ImConnectAckConfig imConnectAckConfig;

    // ch08 万级 QPS：MQ 回调续处理池
    @org.springframework.beans.factory.annotation.Autowired
    @org.springframework.beans.factory.annotation.Qualifier("mqCallbackExecutor")
    private org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor mqCallbackExecutor;
    @Resource
    private SmartGrpcClientManager grpcClientManager;
    @Resource
    private GrpcClientConfig grpcClientConfig;
    @Resource
    private SnowflakeIdService snowflakeIdService;
    @Resource
    private com.xzll.connect.service.C2CMsgRetryService c2CMsgRetryService;
    // ch08 §12.17：入口 MQ 微批量聚合器（nacos im.rocket.producer.ingressBatch* 控制开关/窗口/上限）
    @Resource
    private com.xzll.connect.cluster.mq.C2CIngressBatcher c2CIngressBatcher;
    // ch08 §12.21：按接收方分条的投递执行器（保序+并行）
    @Resource
    private com.xzll.connect.cluster.mq.DeliveryStripeExecutor c2CDeliveryStripeExecutor;

    // ch08批E：MQ 失败日志采样序列（风暴时 1/100 采样，防止日志反压拖垮回调线程）
    private final java.util.concurrent.atomic.AtomicLong mqFailLogSeq = new java.util.concurrent.atomic.AtomicLong();

    @Override
    public MsgType supportMsgType() {
        return MsgType.C2C_SEND;
    }

    /**
     * 处理客户端直连的 C2C 消息（对应原有的 exchange 方法）
     * 
     * 职责：
     * 1. 保存消息到数据库
     * 2. 查找接收人并推送/转发
     */
    @Override
    public void exchange(ChannelHandlerContext ctx, ImProtoRequest protoRequest) {
        log.debug("{}客户端发送单聊消息_开始", TAG);
        
        try {
            // 打印 ImProtoRequest 详细信息
            // ch08批A(P01)：单聊热路径逐消息日志降 DEBUG
            log.debug("{}收到客户端消息 - 消息类型: {}, Payload大小: {} bytes",
                TAG, protoRequest.getType(), protoRequest.getPayload().size());
            
            // 解析 C2CSendReq
            C2CSendReq req = C2CSendReq.parseFrom(protoRequest.getPayload());
            
            // 打印消息详细内容（优化后：chatId已删除，ID改为long）
            log.debug("{}【步骤1-接收消息】clientMsgId(UUID bytes): {}, msgId: {}, from: {}, to: {}, format: {}, time: {}, contentLength: {}",
                TAG, ProtoConverterUtil.bytesToUuidString(req.getClientMsgId()), req.getMsgId(), req.getFrom(), req.getTo(), req.getFormat(), 
                req.getTime(), req.getContent().length());
            
            C2CSendMsgAO packet = convertToAO(req);
            
            // 打印转换后的AO对象信息
            log.debug("{}【步骤2-转换完成】转换后AO - clientMsgId: {}, msgId: {}, fromUserId: {}, toUserId: {}, chatId: {}",
                TAG, packet.getClientMsgId(), packet.getMsgId(), packet.getFromUserId(), packet.getToUserId(), packet.getChatId());
            
            //1. ch08 §12.17：入口微批量优先——启用时消息进聚合器（同队列攒批同步发送，SEND_OK 整批
            // 确认后逐条走确认链路；整批失败逐条走既有失败语义，绝不丢已承诺消息）。
            // 返回 false（未启用/路由未就绪/缓冲满）→ 回退旧逐条同步路径，行为零变化。
            if (c2CIngressBatcher.submit(packet,
                    () -> dispatchConfirmed(ctx, packet),
                    () -> handleMqSendFailure(ctx, packet))) {
                return;
            }

            //2. 逐条同步发送（ch08 v12 作者拍板回归同步）：SEND_OK 返回即 broker 已确认接收
            //（内联重试 2 次，仍失败返回 false → 不发成功 ACK，SDK 超时重发、服务端按 clientMsgId 幂等），
            // 不存在异步版"ACK 已发、消息仍在途"的窗口。确认后的 ACK+投递挪 mqCallbackExecutor（批E 结构保留）。
            if (!c2CMsgProvider.sendC2CMsg(packet)) {
                // v17：失败不裸丢也不只盲登记——延迟 500ms 重试一次，再失败盲登记重试队列（详见 handleMqSendFailure）
                handleMqSendFailure(ctx, packet);
                return;
            }
            dispatchConfirmed(ctx, packet);

            log.debug("{}客户端发送单聊消息_结束", TAG);
        } catch (InvalidProtocolBufferException e) {
            log.error("{}解析 protobuf 消息失败", TAG, e);
        }
    }

    /**
     * ch08 §12.20：broker 已确认入队后的确认链路。ACK 轻写与投递解耦——写帧本身异步微秒级，
     * 直接在当前线程（批量 flush/入口线程）完成，不再与 routeAndDeliver（Redis 路由+gRPC 转发）
     * 同池排队；mqcb 队列积压不再放大 ACK 尾巴（双发 5K 实测 mqcb 队列峰值 1858 时 AckP95=630ms）。
     */
    private void dispatchConfirmed(io.netty.channel.ChannelHandlerContext ctx, C2CSendMsgAO packet) {
        if (imConnectAckConfig != null && imConnectAckConfig.isEarlyAckEnabled()) {
            sendEarlyServerAck(ctx, packet);
        }
        // ch08 §12.21：投递按接收方条带执行——同接收方 routeAndDeliver→登记→推送全链 FIFO
        // （修复推送并行化引入的 reorder/dup），条带间 64 路并行；条带满由执行器内部
        // 回退当前线程直跑（保消息不丢）。ACK 轻写已在上方当前线程完成，不受条带排队影响。
        final long confirmNanos = System.nanoTime();
        c2CDeliveryStripeExecutor.execute(packet.getToUserId(), () -> {
            final long stripeStartNanos = System.nanoTime();
            DV_STRIPE_WAIT.add(stripeStartNanos - confirmNanos);
            DV_COUNT.increment();
            maybeLogDeliveryLatency();
            routeAndDeliver(ctx, packet, stripeStartNanos);
        });
        com.xzll.connect.metrics.ConnectMetrics.MQ_CALLBACK_QUEUE_SIZE.set(
                mqCallbackExecutor.getThreadPoolExecutor() == null
                        ? 0 : mqCallbackExecutor.getThreadPoolExecutor().getQueue().size());
    }

    // ch08压力(2026-09-14)：投递分段计时心跳——条带排队/登记排队/推送本体三段，
    // 定位 8K 合流 DelP99 774-1570ms 尾巴落在哪一段
    static final java.util.concurrent.atomic.LongAdder DV_STRIPE_WAIT =
            new java.util.concurrent.atomic.LongAdder();
    static final java.util.concurrent.atomic.LongAdder DV_REGISTER_WAIT =
            new java.util.concurrent.atomic.LongAdder();
    static final java.util.concurrent.atomic.LongAdder DV_PUSH_NANOS =
            new java.util.concurrent.atomic.LongAdder();
    static final java.util.concurrent.atomic.LongAdder DV_COUNT =
            new java.util.concurrent.atomic.LongAdder();
    private static volatile long dvLastLogMs = System.currentTimeMillis();

    private void maybeLogDeliveryLatency() {
        long now = System.currentTimeMillis();
        if (now - dvLastLogMs < 30_000) {
            return;
        }
        dvLastLogMs = now;
        long n = DV_COUNT.sumThenReset();
        if (n == 0) {
            return;
        }
        log.info("{}投递分段30s: n={}, 条带排队均值={}ms, 登记排队均值={}ms, 推送本体均值={}ms",
                TAG, n,
                DV_STRIPE_WAIT.sumThenReset() / n / 1_000_000,
                DV_REGISTER_WAIT.sumThenReset() / n / 1_000_000,
                DV_PUSH_NANOS.sumThenReset() / n / 1_000_000);
    }

    /**
     * ch08 §12.17：MQ 发送失败兜底（原 exchange 失败段原样抽取，语义不变）——同步发送失败多为
     * broker 瞬时停顿（3s 超时），延迟 500ms 在投递池重试一次：成功 → 确认链路完整（发送方仍能
     * 收到 server-ack，不产生 unsettled）；再失败 → 盲登记重试队列（MQ 若已收则业务幂等，
     * 没收则扫描器补投）。
     */
    private void handleMqSendFailure(io.netty.channel.ChannelHandlerContext ctx, C2CSendMsgAO packet) {
        long n = mqFailLogSeq.incrementAndGet();
        if (n % 100 == 1) {
            log.error("{}【步骤2-MQ同步发送失败】500ms后重试一次，再失败登记重试队列（累计{}次，采样1/100） - clientMsgId: {}, msgId: {}",
                    TAG, n, packet.getClientMsgId(), packet.getMsgId());
        }
        try {
            mqCallbackExecutor.execute(() -> {
                try {
                    Thread.sleep(500);
                } catch (InterruptedException ie) {
                    Thread.currentThread().interrupt();
                }
                if (c2CMsgProvider.sendC2CMsg(packet)) {
                    if (imConnectAckConfig != null && imConnectAckConfig.isEarlyAckEnabled()) {
                        sendEarlyServerAck(ctx, packet);
                    }
                    routeAndDeliver(ctx, packet, System.nanoTime());
                } else {
                    c2CMsgRetryService.addToRetryQueueBatched(packet, null);
                }
            });
        } catch (java.util.concurrent.RejectedExecutionException rej) {
            c2CMsgRetryService.addToRetryQueueBatched(packet, null);
        }
    }

    /**
     * ch08 万级 QPS：broker 确认入队后的投递链路（原 exchange 同步段原样抽取，语义不变）。
     */
    private void routeAndDeliver(io.netty.channel.ChannelHandlerContext ctx, C2CSendMsgAO packet, final long stripeStartNanos) {
        try {
            //2. 获取接收人登录，服务信息，根据状态进行处理
            ReceiveUserDataDTO receiveUserData = super.getReceiveUserDataTemplate(
                packet.getToUserId(), this.redissonUtils);
            
            String channelIdByUserId = receiveUserData.getChannelIdByUserId();
            Channel targetChannel = receiveUserData.getTargetChannel();
            String ipPortStr = receiveUserData.getRouteAddress();
            String userStatus = receiveUserData.getUserStatus();
            ServerInfoDTO serverInfoDTO = receiveUserData.getServerInfoDTO();
            log.debug("{}接收者id:{},在线状态:{},channelId:{},serverInfo:{}",
                TAG, packet.getToUserId(), userStatus, channelIdByUserId, serverInfoDTO);
            
            //3. 根据接收人状态做对应的处理
            if (null != targetChannel && Objects.equals(ImConstant.UserStatus.ON_LINE.getValue().toString(), userStatus)) {
                // 直接发送
                log.debug("{}【步骤3-本地发送】用户{}在线且在本台机器上,将直接发送 - clientMsgId: {}, msgId: {}",
                    TAG, packet.getToUserId(), packet.getClientMsgId(), packet.getMsgId());
                // ch08批B3(R09)：先登记再推送——修复"推送成功但登记前 ACK 先到（remove 空转），
                // 随后登记仍入队 → 5s 后重推造成重复投递"的竞态。v13：登记批量化，推送改为
                // 登记确认后的回调（保序语义不变，Redis Lua 从 ~10K/s 降到 ~批次数/s）。
                com.xzll.connect.metrics.ConnectMetrics.DELIVERY_BRANCH.labels("local").inc();
                c2CMsgRetryService.addToRetryQueueBatched(packet, () -> {
                    // ch08压力：登记排队=推送起点-条带起点（含登记缓冲 flush 延迟）；推送本体单列
                    long pushStartNanos = System.nanoTime();
                    DV_REGISTER_WAIT.add(pushStartNanos - stripeStartNanos);
                    try {
                        sendProtoMsg(targetChannel, buildPushMsgResp(packet), packet);
                    } finally {
                        DV_PUSH_NANOS.add(System.nanoTime() - pushStartNanos);
                    }
                });

            } else if (null == userStatus && null == targetChannel) {
                log.debug("{}【步骤3-离线处理】用户{}不在线，将消息保存至离线表中 - clientMsgId: {}, msgId: {}",
                    TAG, packet.getToUserId(), packet.getClientMsgId(), packet.getMsgId());
                // 发送mq消息，记录离线消息并更新db中消息状态为离线
                com.xzll.connect.metrics.ConnectMetrics.DELIVERY_BRANCH.labels("offline").inc();
                boolean offlineMqSent = c2CMsgProvider.offLineMsg(buildOffLineMsgDTO(packet));
                if (!offlineMqSent) {
                    log.error("{}【离线处理-MQ发送失败】离线状态更新消息发送失败 - clientMsgId: {}, msgId: {}",
                        TAG, packet.getClientMsgId(), packet.getMsgId());
                }
                
            } else if (Objects.isNull(targetChannel) && Objects.equals(ImConstant.UserStatus.ON_LINE.getValue().toString(), userStatus)
                    && StringUtils.isNotBlank(ipPortStr)) {
                log.debug("{}【步骤3-跨服务器转发】用户{}在线但是不在该机器上,跨服务器转发,目标服务器:{} - clientMsgId: {}, msgId: {}",
                    TAG, packet.getToUserId(), ipPortStr, packet.getClientMsgId(), packet.getMsgId());
                
                // 【优化】通过 gRPC 跨服务器转发（直接传递 ImProtoRequest，最小化体积）
                String targetIp = NettyAttrUtil.getIpStr(ipPortStr);
                int targetPort = grpcClientConfig.getDefaultPort();
                try {
                    SmartGrpcClientManager.GrpcStubWrapper stubWrapper = grpcClientManager.getStubByIP(targetIp, targetPort);
                    // v18：跨节点转发异步化——阻塞 stub 每次攥住投递池线程 50-250ms（2/3 消息走跨节点，
                    // 实测 700+ 栈帧卡在 gRPC），是投递尾巴的主源。改 async stub：线程立即释放；
                    // onError（含超时）登记重试队列扫描器补推。安全性由投递墓碑保证——转发超时歧义
                    // （Y 已推送+已删，X 迟到补登记）被墓碑拦截，"已送达永不重推"。
                    // v18b：deadline 回 500ms——async 化后 deadline 只影响"假失败后的重推时机"，
                    // 不再有线程占用代价；Y 端分发 p99 实测 46-159ms（200 节点最慢），500ms 给足余量，
                    // 把跨节点首推失败率压到最低（每次假失败=一次 +2s 重推=一个 on_time miss）。
                    com.xzll.connect.metrics.ConnectMetrics.DELIVERY_BRANCH.labels("forward").inc();
                MessageServiceGrpc.MessageServiceStub asyncStub = MessageServiceGrpc.newStub(
                        stubWrapper.getChannelInfo().getChannel()).withDeadlineAfter(500, java.util.concurrent.TimeUnit.MILLISECONDS);
                    
                    // 构建 C2CSendReq（优化后：使用fixed64和bytes，chatId已删除）
                    C2CSendReq.Builder reqBuilder = C2CSendReq.newBuilder()
                        .setClientMsgId(ProtoConverterUtil.uuidStringToBytes(packet.getClientMsgId())) // UUID -> bytes
                        .setMsgId(ProtoConverterUtil.snowflakeStringToLong(packet.getMsgId())) // string -> fixed64
                        .setFrom(ProtoConverterUtil.snowflakeStringToLong(packet.getFromUserId())) // string -> fixed64
                        .setTo(ProtoConverterUtil.snowflakeStringToLong(packet.getToUserId())) // string -> fixed64
                        .setFormat(packet.getMsgFormat())
                        .setContent(packet.getMsgContent())
                        .setTime(packet.getMsgCreateTime());
                    // chatId 已删除，服务端根据from+to动态拼接
                    // reply_info 透传（fix-chat-write-feedback §3）
                    if (StringUtils.isNotBlank(packet.getReplyToMsgId())) {
                        reqBuilder.setReplyInfo(com.xzll.grpc.ReplyInfo.newBuilder()
                            .setReplyToMsgId(ProtoConverterUtil.snowflakeStringToLong(packet.getReplyToMsgId()))
                            .setReplyToContent(packet.getReplyToContent() == null ? "" : packet.getReplyToContent())
                            .setReplyToUserId(ProtoConverterUtil.snowflakeStringToLong(
                                StringUtils.isNotBlank(packet.getReplyToUserId()) ? packet.getReplyToUserId() : "0"))
                            .setReplyToNickname(packet.getReplyToNickname() == null ? "" : packet.getReplyToNickname())
                            .build());
                    }
                    C2CSendReq c2cReq = reqBuilder.build();
                    
                    log.debug("{}【跨服务器转发-构建请求】目标IP: {}, 转发数据 - clientMsgId: {}, msgId: {}, from: {}, to: {}",
                        TAG, targetIp, packet.getClientMsgId(), packet.getMsgId(), packet.getFromUserId(), packet.getToUserId());
                    
                    // 构建 ImProtoRequest（直接传递，无额外包装）
                    ImProtoRequest forwardRequest = ImProtoRequest.newBuilder()
                        .setType(MsgType.C2C_SEND)
                        .setPayload(com.google.protobuf.ByteString.copyFrom(c2cReq.toByteArray()))
                        .build();
                    
                    // 异步转发：成功由 Y 节点登记+推送；失败/超时由 X 登记重试队列（墓碑防复活）
                    asyncStub.transferC2CMsg(forwardRequest, new io.grpc.stub.StreamObserver<com.xzll.grpc.WebBaseResponse>() {
                        @Override
                        public void onNext(com.xzll.grpc.WebBaseResponse value) {
                            log.debug("{}【跨服务器转发-结果】code={}, msg={} - clientMsgId: {}, msgId: {}",
                                TAG, value.getCode(), value.getMessage(), packet.getClientMsgId(), packet.getMsgId());
                        }

                        @Override
                        public void onError(Throwable t) {
                            log.warn("{}【跨服务器转发-失败】登记重试队列扫描器补推 - clientMsgId: {}, msgId: {}, error: {}",
                                TAG, packet.getClientMsgId(), packet.getMsgId(), t.getMessage());
                            c2CMsgRetryService.addToRetryQueueBatched(packet, null);
                        }

                        @Override
                        public void onCompleted() {
                        }
                    });
                } catch (Exception e) {
                    // 同步段异常（stub 构建/目标不可达）：转发未发出，登记重试队列补推
                    log.error("{}【跨服务器转发-异常】gRPC转发消息失败 - clientMsgId: {}, msgId: {}, error: {}",
                        TAG, packet.getClientMsgId(), packet.getMsgId(), e.getMessage(), e);
                    c2CMsgRetryService.addToRetryQueueBatched(packet, null);
                }
            } else {
                // 【新增】捕获异常状态，帮助诊断问题
                log.warn("{}【步骤3-异常状态】用户{}状态不一致 - targetChannel: {}, userStatus: {}, ipPortStr: {} - clientMsgId: {}, msgId: {}",
                    TAG, packet.getToUserId(), (targetChannel != null ? "存在" : "null"), 
                    userStatus, ipPortStr, packet.getClientMsgId(), packet.getMsgId());
            }
            
            log.debug("{}投递链路完成", TAG);
        } catch (Exception e) {
            log.error("{}投递链路异常（消息已入队，投递由重试/离线机制兜底） - clientMsgId: {}, msgId: {}",
                TAG, packet.getClientMsgId(), packet.getMsgId(), e);
        }
    }
    
    /**
     * 接收并转发跨服务器的 C2C 消息
     * 
     * 职责：
     * 1. 不保存消息（避免重复，消息已在源服务器保存）
     * 2. 二次校验接收人在线状态
     * 3. 直接推送给本地客户端
     */
    @Override
    public WebBaseResponse receiveAndSendMsg(ImProtoRequest protoRequest) {
        log.debug("{}【receiveAndSendMsg开始】目标服务器接收并转发消息", TAG);
        
        try {
            // 解析 C2CSendReq
            C2CSendReq req = C2CSendReq.parseFrom(protoRequest.getPayload());
            log.debug("{}【receiveAndSendMsg-解析】接收到转发消息 - clientMsgId: {}, msgId: {}, from: {}, to: {}",
                TAG, ProtoConverterUtil.bytesToUuidString(req.getClientMsgId()), req.getMsgId(), req.getFrom(), req.getTo());
            
            C2CSendMsgAO packet = convertToAO(req);
            
            // 获取本地接收人信息（v21：走缓存模板——跨节点重推/转发高峰时 Y 端每次 getHash
            // 20-90ms 是转发超时的主源；300ms 缓存与 X 端同源，语义见 MsgHandlerCommonAbstract）
            ReceiveUserDataDTO receiveUserData = getReceiveUserDataTemplate(packet.getToUserId(), redissonUtils);
            Channel targetChannel = receiveUserData.getTargetChannel();
            String userStatus = receiveUserData.getUserStatus();
            
            log.debug("{}【receiveAndSendMsg-状态检查】用户: {}, 在线状态: {}, 本地Channel: {} - clientMsgId: {}, msgId: {}",
                TAG, packet.getToUserId(), userStatus, (targetChannel != null ? "存在" : "不存在"), 
                packet.getClientMsgId(), packet.getMsgId());
            
            // 二次校验接收人在线状态
            if (StringUtils.isNotBlank(userStatus) && null != targetChannel) {
                // 心跳异常检测：如果接收人心跳ping异常，第一时间感知
                // 注意：消息已经在exchange方法中入库（初始状态为"未读"），这里不应该再次保存为离线消息
                // 应该直接返回，不推送，让服务端重推机制来处理（延迟队列会重试推送）
                String channelId = targetChannel.id().asLongText();
                if (isUserHeartbeatAbnormal(targetChannel, channelId, packet.getToUserId())) {
                    // 心跳异常，不推送，加入redis zset等待重推机制处理，重推机制重试3次后 仍旧收不到接收方ack，则判定为离线消息
                    log.warn("{}【receiveAndSendMsg-心跳异常检测】用户{}心跳异常，跳过推送，等待重推机制处理 - clientMsgId: {}, msgId: {}, channelId: {}",
                            TAG, packet.getToUserId(), packet.getClientMsgId(), packet.getMsgId(), channelId);
                    c2CMsgRetryService.addToRetryQueueBatched(packet, null);
                    return WebBaseResponse.returnResultSuccess("接收方心跳异常，已加入重试队列");
                }
                
                log.debug("{}【receiveAndSendMsg-本地发送】跳转后用户{}在线,将直接发送消息 - clientMsgId: {}, msgId: {}",
                    TAG, packet.getClientMsgId(), packet.getMsgId());
                // ch08批B3(R09)：同上，先登记后推送；v13 改批量登记+推送回调（保序不变）
                com.xzll.connect.metrics.ConnectMetrics.DELIVERY_BRANCH.labels("local").inc();
                c2CMsgRetryService.addToRetryQueueBatched(packet,
                        () -> sendProtoMsg(targetChannel, buildPushMsgResp(packet), packet));
            } else {
                log.debug("{}【receiveAndSendMsg-离线处理】跳转后用户{}不在线,将消息保存至离线表中 - clientMsgId: {}, msgId: {}",
                    TAG, packet.getToUserId(), packet.getClientMsgId(), packet.getMsgId());
                // 发送mq消息，记录离线消息并更新db中消息状态为离线
                com.xzll.connect.metrics.ConnectMetrics.DELIVERY_BRANCH.labels("offline").inc();
                boolean offlineMqSent = c2CMsgProvider.offLineMsg(buildOffLineMsgDTO(packet));
                if (!offlineMqSent) {
                    log.error("{}【receiveAndSendMsg-离线处理MQ失败】离线状态更新消息发送失败 - clientMsgId: {}, msgId: {}",
                        TAG, packet.getClientMsgId(), packet.getMsgId());
                    return WebBaseResponse.returnResultError("离线状态更新消息发送失败");
                }
            }
            
            log.debug("{}【receiveAndSendMsg完成】目标服务器接收并转发消息成功 - clientMsgId: {}, msgId: {}",
                TAG, packet.getClientMsgId(), packet.getMsgId());
            return WebBaseResponse.returnResultSuccess("跳转消息成功");
            
        } catch (InvalidProtocolBufferException e) {
            log.error("{}【receiveAndSendMsg-异常】解析 protobuf 消息失败", TAG, e);
            return WebBaseResponse.returnResultError("解析消息失败: " + e.getMessage());
        }
    }
    
    /**
     * 将 C2CSendReq 转换为 C2CSendMsgAO（优化后：适配fixed64和bytes）
     * package-private 便于单测：断言 reply_info(field 10) 透传到 AO（fix-chat-write-feedback §3）。
     */
    C2CSendMsgAO convertToAO(C2CSendReq req) {
        C2CSendMsgAO ao = new C2CSendMsgAO();

        // UUID bytes -> string
        ao.setClientMsgId(ProtoConverterUtil.bytesToUuidString(req.getClientMsgId()));

        // fixed64 -> string（如果客户端传了msgId则使用，否则服务端生成）
        String msgId;
        if (req.getMsgId() > 0) {
            msgId = ProtoConverterUtil.longToSnowflakeString(req.getMsgId());
            log.debug("{}使用客户端传递的msgId: {}", TAG, msgId);
        } else {
            msgId = snowflakeIdService.generateSimpleMessageId();
            log.debug("{}客户端msgId为空，服务端生成新msgId: {}", TAG, msgId);
        }
        ao.setMsgId(msgId);

        // fixed64 -> string
        ao.setFromUserId(ProtoConverterUtil.longToSnowflakeString(req.getFrom()));
        ao.setToUserId(ProtoConverterUtil.longToSnowflakeString(req.getTo()));
        ao.setMsgFormat(req.getFormat());
        ao.setMsgContent(req.getContent());
        ao.setMsgCreateTime(req.getTime() > 0 ? req.getTime() : System.currentTimeMillis());

        // chatId 在proto中已删除，服务端根据from+to动态生成
        ao.setChatId(ChatIdUtils.buildC2CChatId(ImConstant.DEFAULT_BIZ_TYPE, req.getFrom(), req.getTo()));

        // reply_info(field 10) 透传到 AO（fix-chat-write-feedback §3：保存引用关系）
        if (req.hasReplyInfo()) {
            com.xzll.grpc.ReplyInfo ri = req.getReplyInfo();
            ao.setReplyToMsgId(ProtoConverterUtil.longToSnowflakeString(ri.getReplyToMsgId()));
            ao.setReplyToContent(ri.getReplyToContent());
            ao.setReplyToUserId(ProtoConverterUtil.longToSnowflakeString(ri.getReplyToUserId()));
            ao.setReplyToNickname(ri.getReplyToNickname());
        }

        return ao;
    }

    /**
     * 构建推送消息响应（优化后：使用fixed64和bytes，chatId已删除）
     * package-private 便于单测：断言 reply_info 回填下行 push（接收端据此展示引用摘要）。
     */
    C2CMsgPush buildPushMsgResp(C2CSendMsgAO packet) {
        C2CMsgPush.Builder builder = C2CMsgPush.newBuilder()
            .setClientMsgId(ProtoConverterUtil.uuidStringToBytes(packet.getClientMsgId())) // string UUID -> bytes
            .setMsgId(ProtoConverterUtil.snowflakeStringToLong(packet.getMsgId())) // string -> fixed64
            .setFrom(ProtoConverterUtil.snowflakeStringToLong(packet.getFromUserId())) // string -> fixed64
            .setTo(ProtoConverterUtil.snowflakeStringToLong(packet.getToUserId())) // string -> fixed64
            .setFormat(packet.getMsgFormat())
            .setContent(packet.getMsgContent())
            .setTime(packet.getMsgCreateTime());
        // chatId 已删除，客户端根据from+to动态拼接

        // reply_info 回填下行 push（fix-chat-write-feedback §3：接收端展示引用摘要）
        if (StringUtils.isNotBlank(packet.getReplyToMsgId())) {
            builder.setReplyInfo(com.xzll.grpc.ReplyInfo.newBuilder()
                .setReplyToMsgId(ProtoConverterUtil.snowflakeStringToLong(packet.getReplyToMsgId()))
                .setReplyToContent(packet.getReplyToContent() == null ? "" : packet.getReplyToContent())
                .setReplyToUserId(ProtoConverterUtil.snowflakeStringToLong(
                    StringUtils.isNotBlank(packet.getReplyToUserId()) ? packet.getReplyToUserId() : "0"))
                .setReplyToNickname(packet.getReplyToNickname() == null ? "" : packet.getReplyToNickname())
                .build());
        }
        return builder.build();
    }
    
    /**
     * 发送 protobuf 消息（带发送结果检测和失败重推机制）
     * 
     * @param channel 目标Channel
     * @param pushMsg 推送消息
     * @param packet 原始消息包
     */
    private void sendProtoMsg(Channel channel, C2CMsgPush pushMsg, C2CSendMsgAO packet) {
        try {
            log.debug("{}【sendProtoMsg】开始发送消息到客户端 - clientMsgId(bytes): {}, msgId: {}, to: {}",
                TAG, ProtoConverterUtil.bytesToUuidString(pushMsg.getClientMsgId()), pushMsg.getMsgId(), pushMsg.getTo());
            
            ImProtoResponse response = ImProtoResponse.newBuilder()
                .setType(MsgType.C2C_MSG_PUSH)
                .setPayload(com.google.protobuf.ByteString.copyFrom(pushMsg.toByteArray()))
                .setCode(ProtoResponseCode.SUCCESS)
                .build();
            
            byte[] bytes = response.toByteArray();
            ByteBuf buf = Unpooled.wrappedBuffer(bytes);
            
            // 添加发送结果检测（双重保障）
            channel.writeAndFlush(new BinaryWebSocketFrame(buf))
                .addListener(future -> {
                    if (future.isSuccess()) {
                        log.debug("{}【sendProtoMsg成功】消息发送到客户端成功 - clientMsgId: {}, msgId: {}, to: {}, payloadSize: {} bytes",
                            TAG, packet.getClientMsgId(), packet.getMsgId(), packet.getToUserId(), bytes.length);
                    } else {
                        //发送失败（重发由重发机制保障)
                    }
                });
        } catch (Exception e) {
            log.error("{}【sendProtoMsg异常】发送 protobuf 消息异常，保存为离线消息 - clientMsgId: {}, msgId: {}, to: {}, error: {}", 
                TAG, packet.getClientMsgId(), packet.getMsgId(), packet.getToUserId(), e.getMessage(), e);
            //发送异常（重发由重发机制保障)
        }
    }
    
    /**
     * 检查用户心跳是否异常
     * 如果心跳失败次数 > 0，认为用户可能已断网（服务端在120s之后断网清理连接），此时消息应保存为离线消息，待客户端自动重连后  给其推送离线消息
     * 
     * @param channel 用户连接Channel
     * @param channelId 连接ID
     * @param userId 用户ID
     * @return true表示心跳异常，false表示心跳正常
     */
    private boolean isUserHeartbeatAbnormal(Channel channel, String channelId, String userId) {
        if (channel == null || !channel.isActive()) {
            return true; // 连接不存在或不活跃，认为异常
        }
        
        if (StringUtils.isBlank(channelId)) {
            return true; // 没有channelId，无法检查，认为不正常
        }
        
        try {
            // 获取心跳处理器
            HeartBeatHandler heartBeatHandler = SpringUtil.getBean(HeartBeatHandler.class);
            if (heartBeatHandler instanceof NettyServerHeartBeatHandlerImpl) {
                NettyServerHeartBeatHandlerImpl heartbeatHandler = 
                    (NettyServerHeartBeatHandlerImpl) heartBeatHandler;
                
                // 获取心跳失败次数
                int failureCount = heartbeatHandler.getHeartbeatFailureCount(channelId);
                
                if (failureCount > 0) {
                    log.warn("{}【心跳异常检测】用户{}心跳失败次数={}，可能已断网 - channelId: {}", 
                        TAG, userId, failureCount, channelId);
                    return true; // 心跳失败次数 > 0，认为异常
                }
            }
        } catch (Exception e) {
            log.warn("{}【心跳异常检测】检查用户{}心跳状态异常 - channelId: {}, error: {}", 
                TAG, userId, channelId, e.getMessage());
            // 检查异常时，不认为心跳异常，避免误判
        }
        
        return false; // 心跳正常
    }
    
    /**
     * 更新消息为离线
     */
    private C2COffLineMsgAO buildOffLineMsgDTO(C2CSendMsgAO packet) {
        C2COffLineMsgAO build = C2COffLineMsgAO.builder()
            .clientMsgId(packet.getClientMsgId()) // 双轨制：传递客户端消息ID
            .fromUserId(packet.getFromUserId())
            .toUserId(packet.getToUserId())
            .msgStatus(MsgStatusEnum.MsgStatus.OFF_LINE.getCode())
            .msgContent(packet.getMsgContent())
            .msgFormat(packet.getMsgFormat())
            .build();
        build.setMsgId(packet.getMsgId());
        build.setChatId(packet.getChatId());
        build.setMsgCreateTime(packet.getMsgCreateTime());
        return build;
    }

    /**
     * ch08批C：ACK 前移——直接向本节点发送方回 server ACK。
     * 协议格式与 business gRPC 下发完全一致（ImProtoResponse{type=C2C_ACK, payload=C2CAckReq, code=SUCCESS}，
     * from=0、status=SERVER_RECEIVED(1)），SDK 无感知。发送方连接即当前 ctx，无需 gRPC 绕行。
     */
    private void sendEarlyServerAck(io.netty.channel.ChannelHandlerContext ctx, C2CSendMsgAO packet) {
        try {
            C2CAckReq ackReq = C2CAckReq.newBuilder()
                .setClientMsgId(ProtoConverterUtil.uuidStringToBytes(packet.getClientMsgId()))
                .setMsgId(ProtoConverterUtil.snowflakeStringToLong(packet.getMsgId()))
                .setFrom(0L) // ServerAck 场景 from 为空（与 business 下发格式一致）
                .setTo(ProtoConverterUtil.snowflakeStringToLong(packet.getFromUserId())) // ACK 发回发送方
                .setStatus(com.xzll.common.constant.MsgStatusEnum.MsgStatus.SERVER_RECEIVED.getCode())
                .build();
            ImProtoResponse response = ImProtoResponse.newBuilder()
                .setType(MsgType.C2C_ACK)
                .setPayload(com.google.protobuf.ByteString.copyFrom(ackReq.toByteArray()))
                .setCode(ProtoResponseCode.SUCCESS)
                .build();
            ctx.writeAndFlush(new BinaryWebSocketFrame(io.netty.buffer.Unpooled.wrappedBuffer(response.toByteArray())))
                .addListener(f -> {
                    if (f.isSuccess()) {
                        log.debug("{}【ACK前移】已提前确认 - clientMsgId: {}, msgId: {}",
                            TAG, packet.getClientMsgId(), packet.getMsgId());
                    } else {
                        log.warn("{}【ACK前移】提前确认下发失败（business 兜底链路仍在） - clientMsgId: {}, msgId: {}",
                            TAG, packet.getClientMsgId(), packet.getMsgId(), f.cause());
                    }
                });
        } catch (Exception e) {
            log.error("{}【ACK前移】构造/发送提前确认异常（不阻断消息链路） - clientMsgId: {}, msgId: {}",
                TAG, packet.getClientMsgId(), packet.getMsgId(), e);
        }
    }
}
