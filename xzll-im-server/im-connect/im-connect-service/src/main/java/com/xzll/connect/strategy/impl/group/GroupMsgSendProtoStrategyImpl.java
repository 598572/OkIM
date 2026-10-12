package com.xzll.connect.strategy.impl.group;

import com.google.protobuf.InvalidProtocolBufferException;
import com.xzll.common.constant.GroupMemberRole;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.constant.ProtoResponseCode;
import com.xzll.common.pojo.request.GroupSendMsgAO;
import com.xzll.common.util.ChatIdUtils;
import com.xzll.common.util.ProtoConverterUtil;
import com.xzll.common.utils.RedissonUtils;
import com.xzll.connect.cluster.provider.GroupMsgProvider;
import org.redisson.api.RedissonClient;
import org.redisson.client.codec.StringCodec;
import com.xzll.connect.strategy.MsgHandlerCommonAbstract;
import com.xzll.connect.strategy.ProtoMsgHandlerStrategy;
import com.xzll.grpc.GroupSendReq;
import com.xzll.grpc.ImProtoRequest;
import com.xzll.grpc.ImProtoResponse;
import com.xzll.grpc.MsgType;
import io.netty.buffer.ByteBuf;
import io.netty.buffer.Unpooled;
import io.netty.channel.ChannelHandlerContext;
import io.netty.handler.codec.http.websocketx.BinaryWebSocketFrame;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import jakarta.annotation.Resource;
import com.xzll.common.util.msgId.SnowflakeIdService;
import java.util.ArrayList;
import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026-02-04
 * @Description: 群聊消息发送策略（MQ广播方案）
 *
 * 核心职责：
 * 1. 接收客户端发送的群聊消息
 * 2. 校验用户是否在群中
 * 3. 发送MQ广播消息（由各服务器消费后推送）
 * 4. 返回成功响应
 *
 * MQ广播方案特点：
 * - 不遍历成员列表
 * - 不跨服务器gRPC调用
 * - 只负责发送MQ，由各服务器消费MQ后推送
 */
@Slf4j
@Service
public class GroupMsgSendProtoStrategyImpl extends MsgHandlerCommonAbstract implements ProtoMsgHandlerStrategy {

    private static final String TAG = "[群聊消息发送策略]_";

    @Resource
    private RedissonClient redissonClient;
    @Resource
    private GroupMsgProvider groupMsgProvider;
    @Resource
    private SnowflakeIdService snowflakeIdService;
    @Resource
    private com.xzll.connect.cluster.mq.UserGroupCacheMqProvider userGroupCacheMqProvider;

    @Override
    public MsgType supportMsgType() {
        return MsgType.GROUP_SEND;
    }

    /**
     * 处理客户端发送的群聊消息（MQ广播方案）
     *
     * 流程说明：
     * 1. 解析 GroupSendReq
     * 2. 校验用户是否在群中
     * 3. 发送MQ广播消息
     * 4. 返回成功响应
     */
    @Override
    public void exchange(ChannelHandlerContext ctx, ImProtoRequest protoRequest) {
        log.debug("{}客户端发送群聊消息_开始", TAG);

        try {
            // 打印 ImProtoRequest 详细信息
            log.debug("{}收到客户端消息 - 消息类型: {}, Payload大小: {} bytes",
                TAG, protoRequest.getType(), protoRequest.getPayload().size());

            // 解析 GroupSendReq
            GroupSendReq req = GroupSendReq.parseFrom(protoRequest.getPayload());

            // 打印消息详细内容
            log.debug("{}【步骤1-接收消息】msgId: {}, groupId: {}, from: {}, format: {}, time: {}, contentLength: {}",
                TAG, req.getMsgId(), req.getGroupId(),
                req.getFrom(), req.getFormat(), req.getTime(), req.getContent().length());

            GroupSendMsgAO packet = convertToAO(req);

            // 打印转换后的AO对象信息
            log.debug("{}【步骤2-转换完成】转换后AO - msgId: {}, groupId: {}, fromUserId: {}",
                TAG, packet.getMsgId(), packet.getGroupId(), packet.getFromUserId());

            // 【步骤3】校验用户是否在群中
            if (!isGroupMember(packet.getGroupId(), packet.getFromUserId())) {
                log.warn("{}【步骤3-校验失败】用户不在群中 - groupId:{}, userId:{}",
                    TAG, packet.getGroupId(), packet.getFromUserId());
                sendErrorResponse(ctx, ProtoResponseCode.PARAM_ERROR, "您不在该群中");
                return;
            }
            log.debug("{}【步骤3-校验通过】用户在群中 - groupId:{}, userId:{}",
                TAG, packet.getGroupId(), packet.getFromUserId());

            // 【步骤3.5】单人禁言校验（读 group:members 角色缓存的 mute 标记）
            if (isMuted(packet.getGroupId(), packet.getFromUserId())) {
                log.warn("{}【步骤3.5-禁言】用户已被禁言 - groupId:{}, userId:{}",
                    TAG, packet.getGroupId(), packet.getFromUserId());
                sendErrorResponse(ctx, ProtoResponseCode.MUTED, "您已被禁言");
                return;
            }

            // 【步骤3.6】全员禁言校验（群主/管理员豁免）
            if (isAllMuted(packet.getGroupId()) && !isGroupManager(packet.getGroupId(), packet.getFromUserId())) {
                log.warn("{}【步骤3.6-全员禁言】普通成员发言被拒 - groupId:{}, userId:{}",
                    TAG, packet.getGroupId(), packet.getFromUserId());
                sendErrorResponse(ctx, ProtoResponseCode.MUTED, "全员禁言中");
                return;
            }

            // 【步骤4】发送MQ广播消息（同步——v78-s2-f2 实测：受理先行+8线程异步池
            // 在 100 msg/s 下积压雪崩（DelP50=158s），同步发送反而稳定（DelP50=296ms）；
            // sendGroupMsgAsync 保留备用，见 GroupMsgProvider）
            boolean sendResult = groupMsgProvider.sendGroupMsg(packet);
            if (!sendResult) {
                log.error("{}【步骤4-MQ发送失败】往MQ发送群聊消息失败 - groupId:{}, msgId:{}",
                    TAG, packet.getGroupId(), packet.getMsgId());
                sendErrorResponse(ctx, ProtoResponseCode.SYSTEM_ERROR, "发送失败，请稍后重试");
                return;
            }

            log.debug("{}【步骤4-MQ发送成功】往MQ发送群聊消息成功 - groupId:{}, msgId:{}",
                TAG, packet.getGroupId(), packet.getMsgId());

            // 【步骤4.5】处理@成员通知（来源：客户端上行 atUserIds，proto field 11；不再从内容正则抽取）
            List<String> mentionedUserIds = packet.getAtUserIds() != null ? packet.getAtUserIds() : new ArrayList<>();
            if (!mentionedUserIds.isEmpty()) {
                sendMentionNotifications(packet.getGroupId(), packet.getMsgId(),
                    packet.getFromUserId(), mentionedUserIds);
                log.debug("{}【步骤4.5-@成员通知】已发送@成员通知 - groupId:{}, mentionedCount:{}",
                    TAG, packet.getGroupId(), mentionedUserIds.size());
            }

            // 【步骤5】返回成功响应给客户端
            sendSuccessResponse(ctx, packet);

            log.debug("{}客户端发送群聊消息_结束", TAG);

        } catch (InvalidProtocolBufferException e) {
            log.error("{}解析 protobuf 消息失败", TAG, e);
            sendErrorResponse(ctx, ProtoResponseCode.SYSTEM_ERROR, "解析消息失败");
        } catch (Exception e) {
            log.error("{}处理群聊消息异常", TAG, e);
            sendErrorResponse(ctx, ProtoResponseCode.SYSTEM_ERROR, "处理消息异常");
        }
    }

    /**
     * 将 GroupSendReq 转换为 GroupSendMsgAO
     */
    GroupSendMsgAO convertToAO(GroupSendReq req) {
        GroupSendMsgAO ao = new GroupSendMsgAO();

        // GroupSendReq没有clientMsgId字段，所以不设置
        // ao.setClientMsgId(...);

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
        ao.setGroupId(ProtoConverterUtil.longToSnowflakeString(req.getGroupId()));
        ao.setMsgFormat(req.getFormat());
        ao.setMsgContent(req.getContent());
        ao.setMsgCreateTime(req.getTime() > 0 ? req.getTime() : System.currentTimeMillis());

        // chatId 根据groupId生成（群聊会话ID）
        ao.setChatId(ChatIdUtils.buildGroupChatId(ImConstant.DEFAULT_BIZ_TYPE, req.getGroupId()));

        // at_user_ids(field 11) + at_all(field 12)：结构化透传，不再从消息内容正则抽取
        if (req.getAtUserIdsCount() > 0) {
            List<String> atUserIds = new ArrayList<>();
            for (long uid : req.getAtUserIdsList()) {
                atUserIds.add(ProtoConverterUtil.longToSnowflakeString(uid));
            }
            ao.setAtUserIds(atUserIds);
        }
        ao.setAtAll(req.getAtAll());

        // 引用回复（field 10）：透传到 AO，随 MQ 事件落库 + 下行 GroupMsgPush.reply_info(field 15)
        if (req.hasReplyInfo()) {
            ao.setReplyToMsgId(ProtoConverterUtil.longToSnowflakeString(req.getReplyInfo().getReplyToMsgId()));
            ao.setReplyToContent(req.getReplyInfo().getReplyToContent());
            ao.setReplyToUserId(ProtoConverterUtil.longToSnowflakeString(req.getReplyInfo().getReplyToUserId()));
            ao.setReplyToNickname(req.getReplyInfo().getReplyToNickname());
        }

        return ao;
    }

    /**
     * 校验用户是否在群中（fail-closed 策略）
     *
     * 实现策略：
     * 1. 查询用户的群列表缓存：user:groups:{userId} (Sorted Set)
     * 2. 检查该用户的群列表是否包含目标群ID
     *
     * fail-closed 策略：缓存未命中或异常时拒绝请求，触发异步缓存重建
     * 下次请求时缓存已重建，可正常校验
     *
     * @param groupId 群ID
     * @param userId  用户ID
     * @return true-在群中，false-不在群中或缓存未命中
     */
    // ch08 批 F：禁言/角色/全员禁言 2s JVM 缓存（管理动作低频，2s 可见性延迟可接受；
    // 每条群消息省 2-3 次 Redis RTT）
    private final java.util.Map<String, Object> muteValCache = new java.util.concurrent.ConcurrentHashMap<>();
    private final java.util.Map<String, Long> muteValCacheTs = new java.util.concurrent.ConcurrentHashMap<>();
    private static final long MUTE_VAL_CACHE_MS = 2_000L;

    private Object groupMemberValCached(String hashKey, String field) {
        String ck = hashKey + "|" + field;
        long now = System.currentTimeMillis();
        Long ts = muteValCacheTs.get(ck);
        if (ts != null && now - ts < MUTE_VAL_CACHE_MS) {
            return muteValCache.get(ck);
        }
        Object val = redissonClient.getMap(hashKey, StringCodec.INSTANCE).get(field);
        muteValCache.put(ck, val);
        muteValCacheTs.put(ck, now);
        return val;
    }

    private Object groupInfoValCached(String hashKey, String field) {
        String ck = hashKey + "|allMuted";
        long now = System.currentTimeMillis();
        Long ts = muteValCacheTs.get(ck);
        if (ts != null && now - ts < MUTE_VAL_CACHE_MS) {
            return muteValCache.get(ck);
        }
        Object val = redissonClient.getMap(hashKey, StringCodec.INSTANCE).get(field);
        muteValCache.put(ck, val);
        muteValCacheTs.put(ck, now);
        return val;
    }

    private boolean isGroupMember(String groupId, String userId) {
        try {
            String cacheKey = ImConstant.RedisKeyConstant.USER_GROUPS_CACHE_PREFIX + userId;
            org.redisson.api.RScoredSortedSet<String> sortedSet =
                redissonClient.getScoredSortedSet(cacheKey, StringCodec.INSTANCE);

            // ch08 批 F：单次 ZSCORE 判成员（原 isExists+size+contains=3 次 RTT → 1 次）
            Double score = sortedSet.getScore(groupId);
            if (score != null) {
                return true;
            }

            // fail-closed：缓存未命中时拒绝，触发缓存重建（下次请求可正常校验）
            log.warn("{}【群成员校验】缓存未命中，拒绝请求并触发缓存重建 - userId:{}, groupId:{}",
                TAG, userId, groupId);
            triggerCacheRebuild(userId);
            return false;

        } catch (Exception e) {
            log.error("{}【群成员校验】校验异常 - userId:{}, groupId:{}",
                TAG, userId, groupId, e);
            // fail-closed：Redis异常时拒绝
            triggerCacheRebuild(userId);
            return false;
        }
    }

    /**
     * 触发用户群列表缓存重建（异步MQ消息）
     */
    private void triggerCacheRebuild(String userId) {
        try {
            userGroupCacheMqProvider.sendCacheRebuildMessage(userId, "CACHE_MISS_SEND_MSG");
            log.debug("{}已发送缓存重建消息 - userId:{}", TAG, userId);
        } catch (Exception e) {
            log.error("{}发送缓存重建消息失败 - userId:{}", TAG, userId, e);
        }
    }

    /**
     * 单人禁言校验：读 group:members:{groupId} 角色缓存的 mute 标记。
     * 缓存未命中/异常 → fail-open（默认未禁言，避免误拒；mute 不生效但发消息正常）。
     */
    private boolean isMuted(String groupId, String userId) {
        try {
            String cacheKey = ImConstant.RedisKeyConstant.GROUP_MEMBERS_PREFIX + groupId;
            Object val = groupMemberValCached(cacheKey, userId);
            return GroupMemberRole.parseMuted(val == null ? null : val.toString());
        } catch (Exception e) {
            log.warn("{}【禁言校验】读取角色缓存异常，默认未禁言 - groupId:{}, userId:{}", TAG, groupId, userId);
            return false;
        }
    }

    /**
     * 全员禁言校验：读 group:info:{groupId} 的 allMuted 标记。fail-open（默认未禁言）。
     */
    private boolean isAllMuted(String groupId) {
        try {
            String cacheKey = ImConstant.RedisKeyConstant.GROUP_INFO_PREFIX + groupId;
            Object val = groupInfoValCached(cacheKey, "allMuted");
            return "1".equals(val);
        } catch (Exception e) {
            log.warn("{}【全员禁言校验】读取缓存异常，默认未禁言 - groupId:{}", TAG, groupId);
            return false;
        }
    }

    /**
     * 是否群主/管理员（全员禁言豁免）。读 group:members 角色缓存 parseRole。
     * 缓存未命中/异常 → false（不豁免；全员禁言时按 fail-closed 拒绝发送）。
     */
    private boolean isGroupManager(String groupId, String userId) {
        try {
            String cacheKey = ImConstant.RedisKeyConstant.GROUP_MEMBERS_PREFIX + groupId;
            Object val = groupMemberValCached(cacheKey, userId);
            if (val == null) {
                return false;
            }
            int role = GroupMemberRole.parseRole(val.toString());
            return role == 1 || role == 2;
        } catch (Exception e) {
            return false;
        }
    }

    /**
     * 发送@成员通知MQ消息
     * 使用与群消息相同的Topic，通过不同的clusterEventType区分
     * clusterEventType=140 表示群@成员通知
     *
     * @param groupId        群ID
     * @param msgId          消息ID
     * @param fromUserId     发送者ID
     * @param mentionedUserIds 被@的用户ID列表
     */
    private void sendMentionNotifications(String groupId, String msgId,
                                          String fromUserId, List<String> mentionedUserIds) {
        try {
            String mentionedIds = String.join(",", mentionedUserIds);
            boolean result = groupMsgProvider.sendGroupMentionMsg(groupId, msgId, fromUserId, mentionedIds);
            if (result) {
                log.debug("{}【@成员通知MQ发送成功】groupId:{}, msgId:{}, mentionedUserIds:{}",
                    TAG, groupId, msgId, mentionedUserIds);
            } else {
                log.warn("{}【@成员通知MQ发送失败】groupId:{}, msgId:{}",
                    TAG, groupId, msgId);
            }
        } catch (Exception e) {
            log.error("{}【@成员通知MQ发送异常】groupId:{}, msgId:{}", TAG, groupId, msgId, e);
        }
    }

    /**
     * 发送成功响应
     */
    private void sendSuccessResponse(ChannelHandlerContext ctx, GroupSendMsgAO packet) {
        try {
            ImProtoResponse response = ImProtoResponse.newBuilder()
                .setType(MsgType.GROUP_SEND)
                .setCode(ProtoResponseCode.SUCCESS)
                .build();

            byte[] bytes = response.toByteArray();
            ByteBuf buf = Unpooled.wrappedBuffer(bytes);

            ctx.writeAndFlush(new BinaryWebSocketFrame(buf))
                .addListener(future -> {
                    if (future.isSuccess()) {
                        log.debug("{}【发送响应成功】msgId: {}",
                            TAG, packet.getMsgId());
                    } else {
                        log.warn("{}【发送响应失败】msgId: {}",
                            TAG, packet.getMsgId());
                    }
                });

        } catch (Exception e) {
            log.error("{}发送成功响应异常 - msgId:{}", TAG, packet.getMsgId(), e);
        }
    }

    /**
     * 构造错误响应（package-private 便于单测：钉死 code + msg(field4) 下发正确）。
     */
    com.xzll.grpc.ImProtoResponse buildErrorResponse(int code, String msg) {
        return com.xzll.grpc.ImProtoResponse.newBuilder()
            .setType(MsgType.GROUP_SEND)
            .setCode(code)
            .setMsg(msg == null ? "" : msg)
            .build();
    }

    /**
     * 发送错误响应（透传 code + msg(field4)，客户端据此区分"不在群/被禁言/系统异常"）
     */
    private void sendErrorResponse(ChannelHandlerContext ctx, int code, String msg) {
        try {
            ImProtoResponse response = buildErrorResponse(code, msg);

            byte[] bytes = response.toByteArray();
            ByteBuf buf = Unpooled.wrappedBuffer(bytes);

            ctx.writeAndFlush(new BinaryWebSocketFrame(buf));

        } catch (Exception e) {
            log.error("{}发送错误响应异常 - code:{}, msg:{}", TAG, code, msg, e);
        }
    }
}
