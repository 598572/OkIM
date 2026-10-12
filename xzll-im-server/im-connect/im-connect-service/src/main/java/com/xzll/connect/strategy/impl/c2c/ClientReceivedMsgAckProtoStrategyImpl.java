package com.xzll.connect.strategy.impl.c2c;

import com.google.protobuf.InvalidProtocolBufferException;
import com.xzll.common.pojo.request.C2CReceivedMsgAckAO;
import com.xzll.common.util.ChatIdUtils;
import com.xzll.common.util.ProtoConverterUtil;
import com.xzll.common.constant.ImConstant;
import com.xzll.connect.cluster.provider.C2CMsgProvider;
import com.xzll.connect.strategy.ProtoMsgHandlerStrategy;
import com.xzll.grpc.C2CAckReq;
import com.xzll.grpc.ImProtoRequest;
import com.xzll.grpc.MsgType;
import io.netty.channel.ChannelHandlerContext;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import jakarta.annotation.Resource;
import java.util.Collections;

/**
 * @Author: hzz
 * @Date: 2022/1/14 15:20:10
 * @Description: 客户端 ACK 消息 ，Protobuf 处理器
 */
@Slf4j
@Service
public class ClientReceivedMsgAckProtoStrategyImpl implements ProtoMsgHandlerStrategy {

    private static final String TAG = "[Protobuf客户端ACK消息]_";

    @Resource
    private C2CMsgProvider c2CMsgProvider;
    @Resource
    private com.xzll.connect.cluster.provider.ClientAckBatchCollector clientAckBatchCollector;
    @Resource
    private com.xzll.connect.service.C2CMsgRetryService c2CMsgRetryService;

    @Override
    public MsgType supportMsgType() {
        return MsgType.C2C_ACK;
    }

    @Override
    public void exchange(ChannelHandlerContext ctx, ImProtoRequest protoRequest) {
        log.debug("{}开始", TAG);
        
        try {
            // 打印 ImProtoRequest 详细信息
            log.debug("{}收到客户端消息 - 消息类型: {}, Payload大小: {} bytes", 
                TAG, protoRequest.getType(), protoRequest.getPayload().size());
            
            // 解析 C2CAckReq（优化后：clientMsgId=bytes, msgId/from/to=fixed64，chatId已删除）
            C2CAckReq req = C2CAckReq.parseFrom(protoRequest.getPayload());
            
            // 打印消息详细内容（双轨制：显示两个ID，chatId已删除）
            log.debug("{}消息详情 - clientMsgId: {}, serverMsgId: {}, from: {}, to: {}, status: {}", 
                TAG, ProtoConverterUtil.bytesToUuidString(req.getClientMsgId()), req.getMsgId(), req.getFrom(), req.getTo(), req.getStatus());
            
            // 转换为内部 AO 对象
            C2CReceivedMsgAckAO packet = convertToAO(req);
            
            //1. ch08万级QPS：ACK 聚合入批（20ms 窗口一条 MQ 事件，business 侧循环处理）。
            //   ch08修复（dack删除顺序铁律）：删除重试条目必须无条件先行——dack 帧本身即"已送达"
            //   凭证，条目使命到此结束。旧序（先 offer，满则 return）在缓冲打满时会跳过删除：
            //   条目存活到到期被扫描器重推，触发 2s/5s/20s 三连重推风暴（实测单节点窗口 33 万次
            //   offer 失败 → 客户端 59 万重复推送）。缓冲满仅丢业务侧回执（幂等更新可容忍）。
            String msgId = ProtoConverterUtil.longToSnowflakeString(req.getMsgId());
            c2CMsgRetryService.removeFromRetryQueue(msgId);

            boolean ackAccepted = clientAckBatchCollector.offer(packet);
            if (!ackAccepted) {
                log.error("{}客户端ACK批量缓冲已满，丢弃业务侧回执（重试条目已删除，不会重推） - clientMsgId: {}, msgId: {}",
                    TAG, packet.getClientMsgId(), packet.getMsgId());
            }
            
            log.debug("{}结束", TAG);
        } catch (InvalidProtocolBufferException e) {
            log.error("{}解析 protobuf 消息失败", TAG, e);
        }
    }
    
    /**
     * 将 C2CAckReq 转换为 C2CReceivedMsgAckAO（优化后：适配bytes/fixed64，chatId动态生成）
     */
    private C2CReceivedMsgAckAO convertToAO(C2CAckReq req) {
        C2CReceivedMsgAckAO ao = new C2CReceivedMsgAckAO();
        // bytes -> string（UUID）
        ao.setClientMsgId(ProtoConverterUtil.bytesToUuidString(req.getClientMsgId()));
        // fixed64 -> string
        ao.setMsgId(ProtoConverterUtil.longToSnowflakeString(req.getMsgId()));
        ao.setFromUserId(ProtoConverterUtil.longToSnowflakeString(req.getFrom()));
        ao.setToUserId(ProtoConverterUtil.longToSnowflakeString(req.getTo()));
        ao.setMsgStatus(req.getStatus());
        ao.setMsgIds(Collections.singletonList(ProtoConverterUtil.longToSnowflakeString(req.getMsgId())));
        // chatId在proto中已删除，服务端根据from+to动态生成
        ao.setChatId(ChatIdUtils.buildC2CChatId(ImConstant.DEFAULT_BIZ_TYPE, req.getFrom(), req.getTo()));
        return ao;
    }
}
