package com.xzll.connect.grpc;

import cn.hutool.core.lang.Assert;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.constant.ProtoResponseCode;
import com.xzll.common.constant.answercode.AnswerCode;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.util.ProtoConverterUtil;
import com.xzll.common.utils.RedissonUtils;
import com.xzll.connect.netty.channel.LocalChannelManager;
import com.xzll.connect.service.TransferC2CMsgService;
import io.grpc.stub.StreamObserver;
import io.netty.channel.Channel;
import io.netty.buffer.ByteBuf;
import io.netty.buffer.Unpooled;
import io.netty.handler.codec.http.websocketx.BinaryWebSocketFrame;
import lombok.extern.slf4j.Slf4j;
import org.apache.commons.lang3.StringUtils;
import org.springframework.stereotype.Service;

import com.xzll.connect.metrics.ConnectMetrics;

import jakarta.annotation.Resource;
import java.util.Objects;
import java.util.Random;

import com.xzll.grpc.ImProtoResponse;
import com.xzll.grpc.MsgType;
import com.xzll.grpc.C2CAckReq;
import com.xzll.grpc.C2CWithdrawReq;

/**
 * @Author: hzz
 * @Date: 2024/12/19
 * @Description: gRPC消息服务实现，替换原来的Dubbo服务
 */
@Service
@Slf4j
public class MessageServiceGrpcImpl extends com.xzll.grpc.MessageServiceGrpc.MessageServiceImplBase {

    @Resource
    private TransferC2CMsgService transferC2CMsgService;
    
    @Resource
    private RedissonUtils redissonUtils;

    // ch08批A(P06)：故障注入率改配置注入，默认 0（生产无注入）。仅测试环境经 nacos 调整，如 im.grpc.ack.fail-rate
    @org.springframework.beans.factory.annotation.Value("${im.grpc.ack.fail-rate:0}")
    private int failRate;


    @Override
    public void responseServerAck2Client(com.xzll.grpc.ServerAckPush request,
                                       StreamObserver<com.xzll.grpc.WebBaseResponse> responseObserver) {
        io.prometheus.client.Histogram.Timer timer = ConnectMetrics.startGrpcServerCall("responseServerAck2Client");
        try {
            Assert.isTrue(Objects.nonNull(request), "参数错误");
            Assert.isTrue(request.getToUserId() > 0, "发送服务端ack时缺少必填参数");
            
            //  测试模式：模拟ServerAck发送失败（用于测试重试机制）
            if (failRate > 0 && new Random().nextInt(100) < failRate) {
                log.warn("【测试模式】模拟ServerAck发送失败 - clientMsgId: {}, msgId: {}, failRate: {}%", 
                    ProtoConverterUtil.bytesToUuidString(request.getClientMsgId()), request.getMsgId(), failRate);
                
                // 直接抛出异常，触发重试机制
                responseObserver.onError(new io.grpc.StatusRuntimeException(
                    io.grpc.Status.UNAVAILABLE.withDescription("测试模式：模拟发送失败")));
                return;
            }
            
            // 按新协议：构建 C2CAckReq，type=C2C_ACK，通过二进制帧下发（优化后：bytes/fixed64，chatId已删除）
            // 双轨制：包含 clientMsgId 和 serverMsgId
            C2CAckReq ackReq = C2CAckReq.newBuilder()
                    .setClientMsgId(request.getClientMsgId()) //  客户端消息ID（bytes）
                    .setMsgId(request.getMsgId()) // 服务端消息ID（fixed64）
                    .setFrom(0L) // ServerAck场景下from为空
                    .setTo(request.getToUserId()) // fixed64
                    .setStatus(request.getMsgReceivedStatus())
                    // chatId已从proto删除
                    .build();

            ImProtoResponse response = ImProtoResponse.newBuilder()
                    .setType(MsgType.C2C_ACK)
                    .setPayload(com.google.protobuf.ByteString.copyFrom(ackReq.toByteArray()))
                    .setCode(ProtoResponseCode.SUCCESS)
                    .build();

            // fixed64 -> string用于获取channel
            String toUserIdStr = ProtoConverterUtil.longToSnowflakeString(request.getToUserId());
            Channel targetChannel = LocalChannelManager.getChannelByUserId(toUserIdStr);
            boolean result = this.sendProtoToClient(targetChannel, response);
            
            AnswerCode resultAnswer = result ? AnswerCode.SUCCESS : AnswerCode.ERROR;
            com.xzll.grpc.WebBaseResponse grpcResponse = buildGrpcResponse(resultAnswer);
            
            responseObserver.onNext(grpcResponse);
            responseObserver.onCompleted();
            
            // ch08批A(P01)：单聊热路径逐消息成功日志降 DEBUG，指标照常采集
            log.debug("gRPC响应服务端ack成功，用户: {}, 结果: {}", toUserIdStr, result);
            ConnectMetrics.GRPC_SERVER_REQUESTS.labels("responseServerAck2Client", "success").inc();

        } catch (Exception e) {
            ConnectMetrics.GRPC_SERVER_REQUESTS.labels("responseServerAck2Client", "error").inc();
            log.error("gRPC响应服务端ack异常:", e);
            com.xzll.grpc.WebBaseResponse errorResponse = com.xzll.grpc.WebBaseResponse.newBuilder()
                    .setCode(AnswerCode.ERROR.getCode())
                    .setMessage("处理失败: " + e.getMessage())
                    .setSuccess(false)
                    .build();
            responseObserver.onNext(errorResponse);
            responseObserver.onCompleted();
        } finally {
            timer.observeDuration();
        }
    }

    @Override
    public void responseClientAck2Client(com.xzll.grpc.ClientAckPush request,
                                       StreamObserver<com.xzll.grpc.WebBaseResponse> responseObserver) {
        io.prometheus.client.Histogram.Timer timer = ConnectMetrics.startGrpcServerCall("responseClientAck2Client");
        try {
            Assert.isTrue(Objects.nonNull(request), "参数错误");
            Assert.isTrue(request.getToUserId() > 0, "发送客户端ack时缺少必填参数");
            
            // 按新协议：构建 C2CAckReq（未读/已读），type=C2C_ACK（优化后：bytes/fixed64，chatId已删除）
            // 双轨制：包含 clientMsgId 和 serverMsgId
            C2CAckReq ackReq = C2CAckReq.newBuilder()
                    .setClientMsgId(request.getClientMsgId()) // 客户端消息ID（bytes）
                    .setMsgId(request.getMsgId()) // 服务端消息ID（fixed64）
                    .setFrom(0L) // ClientAck场景下from为空
                    .setTo(request.getToUserId()) // fixed64
                    .setStatus(request.getMsgReceivedStatus())
                    // chatId已从proto删除
                    .build();

            ImProtoResponse response = ImProtoResponse.newBuilder()
                    .setType(MsgType.C2C_ACK)
                    .setPayload(com.google.protobuf.ByteString.copyFrom(ackReq.toByteArray()))
                    .setCode(ProtoResponseCode.SUCCESS)
                    .build();

            // fixed64 -> string用于获取channel
            String toUserIdStr = ProtoConverterUtil.longToSnowflakeString(request.getToUserId());
            Channel targetChannel = LocalChannelManager.getChannelByUserId(toUserIdStr);
            boolean result = this.sendProtoToClient(targetChannel, response);
            
            AnswerCode resultAnswer = result ? AnswerCode.SUCCESS : AnswerCode.ERROR;
            com.xzll.grpc.WebBaseResponse grpcResponse = buildGrpcResponse(resultAnswer);
            
            responseObserver.onNext(grpcResponse);
            responseObserver.onCompleted();
            
            log.debug("gRPC响应客户端ack成功，用户: {}, 结果: {}", toUserIdStr, result);
            ConnectMetrics.GRPC_SERVER_REQUESTS.labels("responseClientAck2Client", "success").inc();

        } catch (Exception e) {
            ConnectMetrics.GRPC_SERVER_REQUESTS.labels("responseClientAck2Client", "error").inc();
            log.error("gRPC响应客户端ack异常:", e);
            com.xzll.grpc.WebBaseResponse errorResponse = com.xzll.grpc.WebBaseResponse.newBuilder()
                    .setCode(AnswerCode.ERROR.getCode())
                    .setMessage("处理失败: " + e.getMessage())
                    .setSuccess(false)
                    .build();
            responseObserver.onNext(errorResponse);
            responseObserver.onCompleted();
        } finally {
            timer.observeDuration();
        }
    }

    @Override
    public void sendWithdrawMsg2Client(com.xzll.grpc.WithdrawPush request,
                                     StreamObserver<com.xzll.grpc.WebBaseResponse> responseObserver) {
        io.prometheus.client.Histogram.Timer timer = ConnectMetrics.startGrpcServerCall("sendWithdrawMsg2Client");
        try {
            Assert.isTrue(Objects.nonNull(request), "参数错误");
            
            // 按新协议：构建 C2CWithdrawReq，type=C2C_WITHDRAW（优化后：fixed64，chatId已删除）
            C2CWithdrawReq withdrawReq = C2CWithdrawReq.newBuilder()
                    .setMsgId(request.getMsgId()) // fixed64
                    .setFrom(request.getFromUserId()) // fixed64
                    .setTo(request.getToUserId()) // fixed64
                    // chatId已从proto删除
                    .build();

            ImProtoResponse response = ImProtoResponse.newBuilder()
                    .setType(MsgType.C2C_WITHDRAW)
                    .setPayload(com.google.protobuf.ByteString.copyFrom(withdrawReq.toByteArray()))
                    .setCode(ProtoResponseCode.SUCCESS)
                    .build();

            // fixed64 -> string用于获取channel
            String toUserIdStr = ProtoConverterUtil.longToSnowflakeString(request.getToUserId());
            Channel targetChannel = LocalChannelManager.getChannelByUserId(toUserIdStr);

            boolean result;
            if (targetChannel == null) {
                // feat-withdraw-offline-push：接收方离线，撤回事件入离线队列，上线补推（仿 pushFriendRequest2Client）
                try {
                    String offlineKey = ImConstant.RedisKeyConstant.OFF_LINE_WITHDRAW_KEY + toUserIdStr;
                    redissonUtils.addZSet(offlineKey,
                            java.util.Base64.getEncoder().encodeToString(response.toByteArray()),
                            System.currentTimeMillis());
                    log.info("接收方离线，撤回事件已存离线队列: toUserId={}, msgId={}", toUserIdStr, request.getMsgId());
                    result = true;
                } catch (Exception e) {
                    log.error("保存离线撤回事件失败: toUserId={}, msgId={}", toUserIdStr, request.getMsgId(), e);
                    result = false;
                }
            } else {
                result = this.sendProtoToClient(targetChannel, response);
            }
            
            AnswerCode resultAnswer = result ? AnswerCode.SUCCESS : AnswerCode.ERROR;
            com.xzll.grpc.WebBaseResponse grpcResponse = buildGrpcResponse(resultAnswer);
            
            responseObserver.onNext(grpcResponse);
            responseObserver.onCompleted();
            
            log.info("gRPC发送撤回消息成功，用户: {}, 结果: {}", toUserIdStr, result);
            ConnectMetrics.GRPC_SERVER_REQUESTS.labels("sendWithdrawMsg2Client", "success").inc();

        } catch (Exception e) {
            ConnectMetrics.GRPC_SERVER_REQUESTS.labels("sendWithdrawMsg2Client", "error").inc();
            log.error("gRPC发送撤回消息异常:", e);
            com.xzll.grpc.WebBaseResponse errorResponse = com.xzll.grpc.WebBaseResponse.newBuilder()
                    .setCode(AnswerCode.ERROR.getCode())
                    .setMessage("处理失败: " + e.getMessage())
                    .setSuccess(false)
                    .build();
            responseObserver.onNext(errorResponse);
            responseObserver.onCompleted();
        } finally {
            timer.observeDuration();
        }
    }

    @Override
    public void transferC2CMsg(com.xzll.grpc.ImProtoRequest request,
                              StreamObserver<com.xzll.grpc.WebBaseResponse> responseObserver) {
        io.prometheus.client.Histogram.Timer timer = ConnectMetrics.startGrpcServerCall("transferC2CMsg");
        try {
            // 【优化】直接传递 ImProtoRequest，无需额外包装
            // 体积最小、传输最快、带宽占用最小、序列化最快
            
            // 调用转发服务
            WebBaseResponse result = transferC2CMsgService.transferC2CMsg(request);
            
            com.xzll.grpc.WebBaseResponse grpcResponse = com.xzll.grpc.WebBaseResponse.newBuilder()
                    .setCode(result.getCode())
                    .setMessage(result.getMsg())
                    .setData(result.getData() != null ? result.getData().toString() : "")
                    .setSuccess(result.getCode() == AnswerCode.SUCCESS.getCode())
                    .build();
            
            responseObserver.onNext(grpcResponse);
            responseObserver.onCompleted();
            
            log.debug("gRPC跨服务器转发Protobuf消息成功, msgType: {}, 响应: {}",
                request.getType(), result.getMsg());
            ConnectMetrics.GRPC_SERVER_REQUESTS.labels("transferC2CMsg", "success").inc();

        } catch (Exception e) {
            ConnectMetrics.GRPC_SERVER_REQUESTS.labels("transferC2CMsg", "error").inc();
            log.error("gRPC跨服务器转发Protobuf消息异常:", e);
            com.xzll.grpc.WebBaseResponse errorResponse = com.xzll.grpc.WebBaseResponse.newBuilder()
                    .setCode(AnswerCode.ERROR.getCode())
                    .setMessage("处理失败: " + e.getMessage())
                    .setSuccess(false)
                    .build();
            responseObserver.onNext(errorResponse);
            responseObserver.onCompleted();
        } finally {
            timer.observeDuration();
        }
    }

    /**
     * 发送消息到客户端
     */
    private boolean sendProtoToClient(Channel channel, ImProtoResponse response) {
        try {
            if (Objects.nonNull(channel)) {
                byte[] bytes = response.toByteArray();
                ByteBuf buf = Unpooled.wrappedBuffer(bytes);
                // ch08批B3(R12)：按真实写结果返回——writeAndFlush 异步，无 listener 时连接半关闭/
                // 写缓冲超水位等失败被静默吞掉，gRPC 恒回 SUCCESS，business 的 ACK 重试机制对
                // "真实写失败"完全不触发（7 处下行共用本方法，一并修复）。
                io.netty.channel.ChannelFuture future = channel.writeAndFlush(new BinaryWebSocketFrame(buf));
                // ch08批B3审查(P1-4)：等待上限必须 < 上游 gRPC deadline(1s)，否则调用方永远看不到
                // 真实写结果；900ms 内未完成按失败返回（触发上游 ACK 重试链）
                return future.awaitUninterruptibly(900L) && future.isSuccess();
            }
            log.error("服务端发送protobuf_传入的channel为空，不发送!");
        } catch (Exception e) {
            log.error("服务端发送protobuf_异常:", e);
        }
        return false;
    }

    /**
     * 推送好友请求到客户端
     */
    @Override
    public void pushFriendRequest2Client(com.xzll.grpc.FriendRequestPush request,
                                         StreamObserver<com.xzll.grpc.WebBaseResponse> responseObserver) {
        io.prometheus.client.Histogram.Timer timer = ConnectMetrics.startGrpcServerCall("pushFriendRequest2Client");
        try {
            // fixed64类型，需转换为string用于日志和获取channel
            String toUserIdStr = ProtoConverterUtil.longToSnowflakeString(request.getToUserId());
            log.info("gRPC接收好友请求推送: toUserId={}, fromUserId={}, requestId={}", 
                    toUserIdStr, request.getFromUserId(), request.getRequestId());

            Channel targetChannel = LocalChannelManager.getChannelByUserId(toUserIdStr);
            
            // 检查用户是否在线
            if (targetChannel == null) {
                log.warn("目标用户不在线，将好友请求保存为离线推送: toUserId={}, requestId={}", 
                        toUserIdStr, request.getRequestId());
                
                // 将好友请求保存到 Redis，待用户上线后推送
                try {
                    String offlineKey = ImConstant.RedisKeyConstant.OFF_LINE_FRIEND_REQUEST_KEY + toUserIdStr;
                    
                    // 构建 ImProtoResponse 并序列化为字节数组
                    ImProtoResponse response = ImProtoResponse.newBuilder()
                            .setType(MsgType.FRIEND_REQUEST)  // 好友请求消息类型
                            .setPayload(com.google.protobuf.ByteString.copyFrom(request.toByteArray()))
                            .setCode(ProtoResponseCode.SUCCESS)
                            .build();
                    
                    // 使用 ZSet 存储，score 使用时间戳，便于排序
                    redissonUtils.addZSet(
                            offlineKey, 
                            java.util.Base64.getEncoder().encodeToString(response.toByteArray()),
                            System.currentTimeMillis()
                    );
                    
                    log.info("好友请求已保存为离线推送: toUserId={}, requestId={}", 
                            toUserIdStr, request.getRequestId());
                    responseObserver.onNext(buildGrpcResponse(AnswerCode.SUCCESS));
                } catch (Exception e) {
                    log.error("保存离线好友请求失败: toUserId={}, requestId={}", 
                            toUserIdStr, request.getRequestId(), e);
                    responseObserver.onNext(buildGrpcResponse(AnswerCode.ERROR));
                }
                responseObserver.onCompleted();
                return;
            }

            // 用户在线，直接推送
            ImProtoResponse response = ImProtoResponse.newBuilder()
                    .setType(MsgType.FRIEND_REQUEST)  // 好友请求消息类型
                    .setPayload(com.google.protobuf.ByteString.copyFrom(request.toByteArray()))
                    .setCode(ProtoResponseCode.SUCCESS)
                    .build();

            boolean success = sendProtoToClient(targetChannel, response);
            
            if (success) {
                log.info("好友请求推送成功: toUserId={}, requestId={}", toUserIdStr, request.getRequestId());
                responseObserver.onNext(buildGrpcResponse(AnswerCode.SUCCESS));
            } else {
                log.error("好友请求推送失败: toUserId={}, requestId={}", toUserIdStr, request.getRequestId());
                responseObserver.onNext(buildGrpcResponse(AnswerCode.ERROR));
            }
            responseObserver.onCompleted();
            
        } catch (Exception e) {
            ConnectMetrics.GRPC_SERVER_REQUESTS.labels("pushFriendRequest2Client", "error").inc();
            log.error("gRPC推送好友请求异常:", e);
            com.xzll.grpc.WebBaseResponse errorResponse = com.xzll.grpc.WebBaseResponse.newBuilder()
                    .setCode(AnswerCode.ERROR.getCode())
                    .setMessage("处理失败: " + e.getMessage())
                    .setSuccess(false)
                    .build();
            responseObserver.onNext(errorResponse);
            responseObserver.onCompleted();
        } finally {
            timer.observeDuration();
        }
    }


    /**
     * 推送好友在线状态到客户端（下行）
     * 与好友请求推送同构；presence 是瞬态快照，离线不存 ZSet（好友上线时
     * 客户端进页/回前台的快照刷新兜底），离线仅记日志。
     */
    public void pushPresence2Client(com.xzll.grpc.PresencePush request,
                                    StreamObserver<com.xzll.grpc.WebBaseResponse> responseObserver) {
        io.prometheus.client.Histogram.Timer timer = ConnectMetrics.startGrpcServerCall("pushPresence2Client");
        try {
            String toUserIdStr = ProtoConverterUtil.longToSnowflakeString(request.getToUserId());
            String fromUserIdStr = ProtoConverterUtil.longToSnowflakeString(request.getFromUserId());
            log.info("gRPC接收在线状态推送: toUserId={}, fromUserId={}, online={}",
                    toUserIdStr, fromUserIdStr, request.getOnline());

            Channel targetChannel = LocalChannelManager.getChannelByUserId(toUserIdStr);
            if (targetChannel == null) {
                // presence 瞬态：离线不补推（快照刷新兜底），仅记日志
                log.debug("目标用户不在线，跳过在线状态推送: toUserId={}, fromUserId={}, online={}",
                        toUserIdStr, fromUserIdStr, request.getOnline());
                responseObserver.onNext(buildGrpcResponse(AnswerCode.SUCCESS));
                responseObserver.onCompleted();
                return;
            }

            ImProtoResponse response = ImProtoResponse.newBuilder()
                    .setType(MsgType.PRESENCE_PUSH)
                    .setPayload(com.google.protobuf.ByteString.copyFrom(request.toByteArray()))
                    .setCode(ProtoResponseCode.SUCCESS)
                    .build();

            boolean success = sendProtoToClient(targetChannel, response);
            if (success) {
                log.info("在线状态推送成功: toUserId={}, fromUserId={}, online={}",
                        toUserIdStr, fromUserIdStr, request.getOnline());
                responseObserver.onNext(buildGrpcResponse(AnswerCode.SUCCESS));
            } else {
                log.error("在线状态推送失败: toUserId={}, fromUserId={}", toUserIdStr, fromUserIdStr);
                responseObserver.onNext(buildGrpcResponse(AnswerCode.ERROR));
            }
            responseObserver.onCompleted();
        } catch (Exception e) {
            ConnectMetrics.GRPC_SERVER_REQUESTS.labels("pushPresence2Client", "error").inc();
            log.error("gRPC推送在线状态异常:", e);
            com.xzll.grpc.WebBaseResponse errorResponse = com.xzll.grpc.WebBaseResponse.newBuilder()
                    .setCode(AnswerCode.ERROR.getCode())
                    .setMessage("处理失败: " + e.getMessage())
                    .setSuccess(false)
                    .build();
            responseObserver.onNext(errorResponse);
            responseObserver.onCompleted();
        } finally {
            timer.observeDuration();
        }
    }

    /**
     * 推送单聊消息到客户端（下行，服务端程序化发消息用，如通话终态消息）
     * 在线则 WS 推 C2C_MSG_PUSH；离线返回 success=false，由 im-business 走 C2C 离线机制（mongo+MobPush+上线拉取）
     */
    @Override
    public void pushC2CMsg2Client(com.xzll.grpc.C2CMsgPush request,
                                  StreamObserver<com.xzll.grpc.WebBaseResponse> responseObserver) {
        io.prometheus.client.Histogram.Timer timer = ConnectMetrics.startGrpcServerCall("pushC2CMsg2Client");
        try {
            String toUserIdStr = ProtoConverterUtil.longToSnowflakeString(request.getTo());
            // ch08批A(P01)：单聊推送热路径逐消息日志降 DEBUG
            log.debug("gRPC接收C2C消息推送: toUserId={}, msgId={}, from={}",
                    toUserIdStr, request.getMsgId(), request.getFrom());

            Channel targetChannel = LocalChannelManager.getChannelByUserId(toUserIdStr);

            if (targetChannel == null) {
                log.info("接收方不在线，C2C消息交离线机制处理: toUserId={}, msgId={}", toUserIdStr, request.getMsgId());
                responseObserver.onNext(com.xzll.grpc.WebBaseResponse.newBuilder()
                        .setCode(AnswerCode.ERROR.getCode())
                        .setSuccess(false)
                        .build());
                responseObserver.onCompleted();
                return;
            }

            ImProtoResponse response = ImProtoResponse.newBuilder()
                    .setType(MsgType.C2C_MSG_PUSH)
                    .setPayload(com.google.protobuf.ByteString.copyFrom(request.toByteArray()))
                    .setCode(ProtoResponseCode.SUCCESS)
                    .build();
            boolean success = sendProtoToClient(targetChannel, response);
            if (success) {
                log.debug("C2C消息推送成功: toUserId={}, msgId={}", toUserIdStr, request.getMsgId());
            } else {
                log.error("C2C消息推送失败: toUserId={}, msgId={}", toUserIdStr, request.getMsgId());
            }
            responseObserver.onNext(com.xzll.grpc.WebBaseResponse.newBuilder()
                    .setCode(success ? AnswerCode.SUCCESS.getCode() : AnswerCode.ERROR.getCode())
                    .setSuccess(success)
                    .build());
            responseObserver.onCompleted();
        } catch (Exception e) {
            ConnectMetrics.GRPC_SERVER_REQUESTS.labels("pushC2CMsg2Client", "error").inc();
            log.error("gRPC推送C2C消息异常: toUserId={}", request.getTo(), e);
            com.xzll.grpc.WebBaseResponse errorResponse = com.xzll.grpc.WebBaseResponse.newBuilder()
                    .setCode(AnswerCode.ERROR.getCode())
                    .setMessage("处理失败: " + e.getMessage())
                    .setSuccess(false)
                    .build();
            responseObserver.onNext(errorResponse);
            responseObserver.onCompleted();
        } finally {
            timer.observeDuration();
        }
    }

    /**
     * 推送好友响应到客户端
     */
    @Override
    public void pushFriendResponse2Client(com.xzll.grpc.FriendResponsePush request,
                                          StreamObserver<com.xzll.grpc.WebBaseResponse> responseObserver) {
        io.prometheus.client.Histogram.Timer timer = ConnectMetrics.startGrpcServerCall("pushFriendResponse2Client");
        try {
            // fixed64类型，需转换为string用于日志和获取channel
            String toUserIdStr = ProtoConverterUtil.longToSnowflakeString(request.getToUserId());
            log.info("gRPC接收好友响应推送: toUserId={}, fromUserId={}, requestId={}, status={}", 
                    toUserIdStr, request.getFromUserId(), request.getRequestId(), request.getStatus());

            Channel targetChannel = LocalChannelManager.getChannelByUserId(toUserIdStr);
            
            // 检查用户是否在线
            if (targetChannel == null) {
                log.warn("目标用户不在线，将好友响应保存为离线推送: toUserId={}, requestId={}", 
                        toUserIdStr, request.getRequestId());
                
                // 将好友响应保存到 Redis，待用户上线后推送
                try {
                    String offlineKey = ImConstant.RedisKeyConstant.OFF_LINE_FRIEND_RESPONSE_KEY + toUserIdStr;
                    
                    // 构建 ImProtoResponse 并序列化为字节数组
                    ImProtoResponse response = ImProtoResponse.newBuilder()
                            .setType(MsgType.FRIEND_RESPONSE)  // 好友响应消息类型
                            .setPayload(com.google.protobuf.ByteString.copyFrom(request.toByteArray()))
                            .setCode(ProtoResponseCode.SUCCESS)
                            .build();
                    
                    // 使用 ZSet 存储，score 使用时间戳，便于排序
                    redissonUtils.addZSet(
                            offlineKey, 
                            java.util.Base64.getEncoder().encodeToString(response.toByteArray()),
                            System.currentTimeMillis()
                    );
                    
                    log.info("好友响应已保存为离线推送: toUserId={}, requestId={}", 
                            toUserIdStr, request.getRequestId());
                    responseObserver.onNext(buildGrpcResponse(AnswerCode.SUCCESS));
                } catch (Exception e) {
                    log.error("保存离线好友响应失败: toUserId={}, requestId={}", 
                            toUserIdStr, request.getRequestId(), e);
                    responseObserver.onNext(buildGrpcResponse(AnswerCode.ERROR));
                }
                responseObserver.onCompleted();
                return;
            }

            // 用户在线，直接推送
            ImProtoResponse response = ImProtoResponse.newBuilder()
                    .setType(MsgType.FRIEND_RESPONSE)  // 好友响应消息类型
                    .setPayload(com.google.protobuf.ByteString.copyFrom(request.toByteArray()))
                    .setCode(ProtoResponseCode.SUCCESS)
                    .build();

            boolean success = sendProtoToClient(targetChannel, response);
            
            if (success) {
                log.info("好友响应推送成功: toUserId={}, requestId={}", toUserIdStr, request.getRequestId());
                responseObserver.onNext(buildGrpcResponse(AnswerCode.SUCCESS));
            } else {
                log.error("好友响应推送失败: toUserId={}, requestId={}", toUserIdStr, request.getRequestId());
                responseObserver.onNext(buildGrpcResponse(AnswerCode.ERROR));
            }
            responseObserver.onCompleted();
            
        } catch (Exception e) {
            ConnectMetrics.GRPC_SERVER_REQUESTS.labels("pushFriendResponse2Client", "error").inc();
            log.error("gRPC推送好友响应异常:", e);
            com.xzll.grpc.WebBaseResponse errorResponse = com.xzll.grpc.WebBaseResponse.newBuilder()
                    .setCode(AnswerCode.ERROR.getCode())
                    .setMessage("处理失败: " + e.getMessage())
                    .setSuccess(false)
                    .build();
            responseObserver.onNext(errorResponse);
            responseObserver.onCompleted();
        } finally {
            timer.observeDuration();
        }
    }

    /**
     * 构建gRPC响应
     */
    private com.xzll.grpc.WebBaseResponse buildGrpcResponse(AnswerCode answerCode) {
        return com.xzll.grpc.WebBaseResponse.newBuilder()
                .setCode(answerCode.getCode())
                .setMessage(answerCode.getMessage())
                .setSuccess(answerCode == AnswerCode.SUCCESS)
                .build();
    }

} 