package com.xzll.connect.strategy.impl.group;

import com.google.protobuf.InvalidProtocolBufferException;
import com.xzll.common.constant.GroupMemberRole;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.constant.ProtoResponseCode;
import com.xzll.common.pojo.request.GroupWithdrawMsgAO;
import com.xzll.common.util.ChatIdUtils;
import com.xzll.common.util.ProtoConverterUtil;
import com.xzll.common.utils.RedissonUtils;
import com.xzll.connect.cluster.provider.GroupMsgProvider;
import com.xzll.connect.strategy.MsgHandlerCommonAbstract;
import com.xzll.connect.strategy.ProtoMsgHandlerStrategy;
import com.xzll.grpc.GroupWithdrawReq;
import com.xzll.grpc.ImProtoRequest;
import com.xzll.grpc.ImProtoResponse;
import com.xzll.grpc.MsgType;
import io.netty.buffer.ByteBuf;
import io.netty.buffer.Unpooled;
import io.netty.channel.ChannelHandlerContext;
import io.netty.handler.codec.http.websocketx.BinaryWebSocketFrame;
import lombok.extern.slf4j.Slf4j;
import org.redisson.api.RedissonClient;
import org.redisson.client.codec.StringCodec;
import org.springframework.stereotype.Service;

import jakarta.annotation.Resource;

/**
 * @Author: hzz
 * @Date: 2026-04-14
 * @Description: 群聊消息撤回策略（MQ广播方案）
 *
 * 核心职责：
 * 1. 接收客户端发送的群聊消息撤回请求
 * 2. 校验撤回权限（发送者本人 或 群主/管理员）
 * 3. 校验用户是否在群中
 * 4. 发送MQ广播消息（由各服务器消费后推送撤回通知给群成员）
 * 5. 返回成功响应
 *
 * 撤回权限规则：
 * - 发送者本人可以撤回自己的消息
 * - 群主/管理员可以撤回群内任何人的消息
 *
 * MQ广播方案特点：
 * - 不遍历成员列表
 * - 不跨服务器gRPC调用
 * - 只负责发送MQ，由各服务器消费MQ后推送撤回通知
 */
@Slf4j
@Service
public class GroupMsgWithdrawProtoStrategyImpl extends MsgHandlerCommonAbstract implements ProtoMsgHandlerStrategy {

    private static final String TAG = "[群聊消息撤回策略]_";

    /**
     * 群成员角色：普通成员
     */
    private static final String ROLE_MEMBER = "member";
    /**
     * 群成员角色：管理员
     */
    private static final String ROLE_ADMIN = "admin";
    /**
     * 群成员角色：群主
     */
    private static final String ROLE_OWNER = "owner";

    /**
     * 撤回时间限制：2分钟（毫秒）
     */
    private static final long WITHDRAW_TIME_LIMIT_MS = 2 * 60 * 1000L;

    @Resource
    private RedissonClient redissonClient;
    @Resource
    private GroupMsgProvider groupMsgProvider;
    @Resource
    private com.xzll.connect.cluster.mq.UserGroupCacheMqProvider userGroupCacheMqProvider;

    @Override
    public MsgType supportMsgType() {
        return MsgType.GROUP_WITHDRAW;
    }

    /**
     * 处理客户端发送的群聊消息撤回请求（MQ广播方案）
     *
     * 流程说明：
     * 1. 解析 GroupWithdrawReq
     * 2. 校验用户是否在群中
     * 3. 校验撤回权限（发送者本人 或 群主/管理员）
     * 4. 发送MQ广播消息
     * 5. 返回成功响应
     */
    @Override
    public void exchange(ChannelHandlerContext ctx, ImProtoRequest protoRequest) {
        log.debug("{}客户端发送群聊撤回_开始", TAG);

        try {
            // 打印 ImProtoRequest 详细信息
            log.debug("{}收到客户端消息 - 消息类型: {}, Payload大小: {} bytes",
                TAG, protoRequest.getType(), protoRequest.getPayload().size());

            // 解析 GroupWithdrawReq
            GroupWithdrawReq req = GroupWithdrawReq.parseFrom(protoRequest.getPayload());

            // 打印消息详细内容
            log.debug("{}消息详情 - msgId: {}, from: {}, groupId: {}, withdrawTime: {}",
                TAG, req.getMsgId(), req.getFrom(), req.getGroupId(), req.getWithdrawTime());

            // 参数校验（fixed64不会为空，但需要检查是否>0）
            if (req.getMsgId() <= 0 || req.getFrom() <= 0 || req.getGroupId() <= 0) {
                log.warn("{}缺少必填参数 - msgId: {}, from: {}, groupId: {}",
                    TAG, req.getMsgId(), req.getFrom(), req.getGroupId());
                sendErrorResponse(ctx, ProtoResponseCode.PARAM_ERROR);
                return;
            }

            String fromUserId = ProtoConverterUtil.longToSnowflakeString(req.getFrom());
            String groupId = ProtoConverterUtil.longToSnowflakeString(req.getGroupId());

            // 【步骤2】校验用户是否在群中
            if (!isGroupMember(groupId, fromUserId)) {
                log.warn("{}【步骤2-校验失败】用户不在群中 - groupId:{}, userId:{}",
                    TAG, groupId, fromUserId);
                sendErrorResponse(ctx, ProtoResponseCode.PARAM_ERROR);
                return;
            }
            log.debug("{}【步骤2-校验通过】用户在群中 - groupId:{}, userId:{}",
                TAG, groupId, fromUserId);

            // 【步骤3】校验撤回权限（发送者本人 或 群主/管理员）
            // 注：此处校验操作人是否为消息发送者本人或群管理员
            // 完整的消息发送者校验需在消费端查DB确认，此处先校验群角色
            String role = getGroupRole(groupId, fromUserId);
            log.debug("{}【步骤3-角色查询】用户角色 - groupId:{}, userId:{}, role:{}",
                TAG, groupId, fromUserId, role);

            boolean isAdmin = ROLE_ADMIN.equals(role) || ROLE_OWNER.equals(role);

            // 【步骤3.1】撤回时间限制校验（2分钟内可撤回）
            // 客户端传入原始消息的msgCreateTime，服务端校验是否超过2分钟
            long msgCreateTime = req.getMsgCreateTime();
            if (msgCreateTime > 0) {
                long elapsed = System.currentTimeMillis() - msgCreateTime;
                if (elapsed > WITHDRAW_TIME_LIMIT_MS) {
                    log.warn("{}【步骤3.1-超时校验失败】消息超过2分钟不可撤回 - msgId:{}, elapsed:{}ms",
                        TAG, req.getMsgId(), elapsed);
                    sendErrorResponse(ctx, ProtoResponseCode.PARAM_ERROR);
                    return;
                }
                log.debug("{}【步骤3.1-超时校验通过】消息在2分钟内 - msgId:{}, elapsed:{}ms",
                    TAG, req.getMsgId(), elapsed);
            } else {
                // msgCreateTime未传入，仅做withdrawTime合理性校验
                long currentTime = System.currentTimeMillis();
                long withdrawTime = req.getWithdrawTime();
                if (withdrawTime > 0 && withdrawTime > currentTime) {
                    log.warn("{}【步骤3.1-时间校验失败】撤回时间异常（未来时间） - msgId:{}, withdrawTime:{}, currentTime:{}",
                        TAG, req.getMsgId(), withdrawTime, currentTime);
                    sendErrorResponse(ctx, ProtoResponseCode.PARAM_ERROR);
                    return;
                }
                // 消费端将做精确的2分钟校验（从DB查询msgCreateTime）
                log.debug("{}【步骤3.1-无msgCreateTime】消费端需从DB查询并校验时间 - msgId:{}",
                    TAG, req.getMsgId());
            }

            // 【步骤3.2】普通成员撤回权限校验（SEC-32：广播前前置校验）
            // 原实现放行普通成员广播、把"是否消息发送者"留给消费端——但消费端校验只能拦
            // DB 落库，拦不住已广播的撤回通知（越权假撤回+假成功 ack，round 7 群撤回干净
            // 复测 G2/G3 实证）。现用落库时写入的 Redis 发送者索引在广播前反查：普通成员
            // 仅当索引证实自己是消息发送者时放行广播；索引缺失/不匹配一律拒绝
            // （fail-closed；超撤回窗的消息索引已过期，此处同样拒绝，与消费端时间窗语义一致）。
            // 管理员/群主分支保持现状（消费端 isOperatorAdmin 二次校验兜底）。
            if (!isAdmin) {
                String senderIdx = (String) redissonClient.getBucket(
                        ImConstant.RedisKeyConstant.GROUP_MSG_SENDER_PREFIX + req.getMsgId(),
                        StringCodec.INSTANCE).get();
                boolean isSender = senderIdx != null
                        && senderIdx.equals(ProtoConverterUtil.longToSnowflakeString(req.getFrom()));
                if (!isSender) {
                    log.warn("{}【步骤3.2-越权拦截】普通成员撤回非本人消息（SEC-32） - operator:{}, groupId:{}, msgId:{}, indexSender:{}",
                        TAG, fromUserId, groupId, req.getMsgId(), senderIdx);
                    sendErrorResponse(ctx, ProtoResponseCode.PARAM_ERROR);
                    return;
                }
                log.debug("{}【步骤3.2-普通成员撤回本人消息】索引证实发送者 - operator:{}, msgId:{}",
                    TAG, fromUserId, req.getMsgId());
            }

            // 转换为内部 AO 对象
            GroupWithdrawMsgAO packet = convertToAO(req, isAdmin);

            // 【步骤4】发送MQ广播消息（广播撤回通知给所有群成员所在的服务器）
            boolean sendResult = groupMsgProvider.sendGroupWithdrawMsg(packet);
            if (!sendResult) {
                log.error("{}【步骤4-MQ发送失败】往MQ发送群撤回消息失败 - groupId:{}, msgId:{}, fromUserId:{}",
                    TAG, packet.getGroupId(), packet.getMsgId(), packet.getFromUserId());
                sendErrorResponse(ctx, ProtoResponseCode.SYSTEM_ERROR);
                return;
            }

            log.debug("{}【步骤4-MQ发送成功】往MQ发送群撤回消息成功 - groupId:{}, msgId:{}, fromUserId:{}",
                TAG, packet.getGroupId(), packet.getMsgId(), packet.getFromUserId());

            // 【步骤5】返回成功响应给客户端
            sendSuccessResponse(ctx, packet);

            log.debug("{}客户端发送群聊撤回_结束", TAG);

        } catch (InvalidProtocolBufferException e) {
            log.error("{}解析 protobuf 消息失败", TAG, e);
            sendErrorResponse(ctx, ProtoResponseCode.SYSTEM_ERROR);
        } catch (Exception e) {
            log.error("{}处理群聊撤回异常", TAG, e);
            sendErrorResponse(ctx, ProtoResponseCode.SYSTEM_ERROR);
        }
    }

    /**
     * 将 GroupWithdrawReq 转换为 GroupWithdrawMsgAO
     */
    private GroupWithdrawMsgAO convertToAO(GroupWithdrawReq req, boolean isAdmin) {
        GroupWithdrawMsgAO ao = new GroupWithdrawMsgAO();

        // fixed64 -> string
        ao.setMsgId(ProtoConverterUtil.longToSnowflakeString(req.getMsgId()));
        ao.setFromUserId(ProtoConverterUtil.longToSnowflakeString(req.getFrom()));
        ao.setGroupId(ProtoConverterUtil.longToSnowflakeString(req.getGroupId()));
        ao.setWithdrawFlag(1); // 1表示已撤回
        ao.setWithdrawTime(req.getWithdrawTime() > 0 ? req.getWithdrawTime() : System.currentTimeMillis());
        ao.setIsAdmin(isAdmin);

        // chatId 根据groupId生成（群聊会话ID）
        ao.setChatId(ChatIdUtils.buildGroupChatId(ImConstant.DEFAULT_BIZ_TYPE, req.getGroupId()));

        return ao;
    }

    /**
     * 校验用户是否在群中（fail-closed 策略）
     *
     * 实现策略：
     * 查询用户的群列表缓存：user:groups:{userId} (Sorted Set)
     * 检查该用户的群列表是否包含目标群ID
     *
     * fail-closed：缓存未命中或异常时拒绝请求，触发异步缓存重建
     *
     * @param groupId 群ID
     * @param userId  用户ID
     * @return true-在群中，false-不在群中或缓存未命中
     */
    private boolean isGroupMember(String groupId, String userId) {
        try {
            String cacheKey = ImConstant.RedisKeyConstant.USER_GROUPS_CACHE_PREFIX + userId;
            org.redisson.api.RScoredSortedSet<String> sortedSet =
                redissonClient.getScoredSortedSet(cacheKey, StringCodec.INSTANCE);

            if (sortedSet.isExists() && sortedSet.size() > 0) {
                boolean isMember = sortedSet.contains(groupId);
                if (!isMember) {
                    log.warn("{}【群成员校验】用户不在群中 - userId:{}, groupId:{}",
                        TAG, userId, groupId);
                }
                return isMember;
            }

            // fail-closed：缓存未命中时拒绝，触发缓存重建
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

    private void triggerCacheRebuild(String userId) {
        try {
            userGroupCacheMqProvider.sendCacheRebuildMessage(userId, "CACHE_MISS_WITHDRAW");
            log.debug("{}已发送缓存重建消息 - userId:{}", TAG, userId);
        } catch (Exception e) {
            log.error("{}触发缓存重建失败 - userId:{}", TAG, userId, e);
        }
    }

    /**
     * 获取用户在群中的角色
     *
     * 实现策略：
     * 查询群成员信息缓存：group:members:{groupId} (Hash)
     * field 为 userId，value 为角色信息 (member/admin/owner)
     *
     * @param groupId 群ID
     * @param userId  用户ID
     * @return 角色 (member/admin/owner)，异常返回 "member"
     */
    private String getGroupRole(String groupId, String userId) {
        try {
            String cacheKey = ImConstant.RedisKeyConstant.GROUP_MEMBERS_PREFIX + groupId;
            Object role = redissonClient.getMap(cacheKey, StringCodec.INSTANCE).get(userId);

            if (role != null) {
                // value 格式 "role:muteFlag"，取角色段（兼容旧纯 role 格式）
                String roleStr = GroupMemberRole.toCacheValue(GroupMemberRole.parseRole(role.toString()));
                log.debug("{}【角色查询】groupId:{}, userId:{}, role:{}", TAG, groupId, userId, roleStr);
                return roleStr;
            }

            log.warn("{}【角色查询】缓存未命中，默认为普通成员 - groupId:{}, userId:{}",
                TAG, groupId, userId);
            return ROLE_MEMBER;
        } catch (Exception e) {
            log.error("{}【角色查询】查询异常 - groupId:{}, userId:{}",
                TAG, groupId, userId, e);
            return ROLE_MEMBER;
        }
    }

    /**
     * 发送成功响应
     */
    private void sendSuccessResponse(ChannelHandlerContext ctx, GroupWithdrawMsgAO packet) {
        try {
            ImProtoResponse response = ImProtoResponse.newBuilder()
                .setType(MsgType.GROUP_WITHDRAW)
                .setCode(ProtoResponseCode.SUCCESS)
                .build();

            byte[] bytes = response.toByteArray();
            ByteBuf buf = Unpooled.wrappedBuffer(bytes);

            ctx.writeAndFlush(new BinaryWebSocketFrame(buf))
                .addListener(future -> {
                    if (future.isSuccess()) {
                        log.debug("{}【发送响应成功】msgId: {}", TAG, packet.getMsgId());
                    } else {
                        log.warn("{}【发送响应失败】msgId: {}", TAG, packet.getMsgId());
                    }
                });

        } catch (Exception e) {
            log.error("{}发送成功响应异常 - msgId:{}", TAG, packet.getMsgId(), e);
        }
    }

    /**
     * 发送错误响应
     */
    private void sendErrorResponse(ChannelHandlerContext ctx, int errorCode) {
        try {
            ImProtoResponse response = ImProtoResponse.newBuilder()
                .setType(MsgType.GROUP_WITHDRAW)
                .setCode(errorCode)
                .build();

            byte[] bytes = response.toByteArray();
            ByteBuf buf = Unpooled.wrappedBuffer(bytes);

            ctx.writeAndFlush(new BinaryWebSocketFrame(buf));

        } catch (Exception e) {
            log.error("{}发送错误响应异常", TAG, e);
        }
    }
}
