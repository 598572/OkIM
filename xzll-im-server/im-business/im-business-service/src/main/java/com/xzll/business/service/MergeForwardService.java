package com.xzll.business.service;

import cn.hutool.json.JSONUtil;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.xzll.business.dto.request.MergeForwardRequest;
import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.handler.c2c.C2CSendMsgHandler;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.business.repository.ImC2CMsgRecordMongoRepository;
import com.xzll.business.repository.ImGroupMsgRecordMongoRepository;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.entity.ImUserDO;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.common.util.ChatIdUtils;
import com.xzll.common.util.msgId.SnowflakeIdService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.apache.commons.lang3.StringUtils;
import org.springframework.stereotype.Service;

import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.stream.Collectors;

/**
 * 合并转发 Service
 *
 * 对标微信"合并转发"：把源会话中选中的多条消息合并成一条"聊天记录"消息（msgFormat=11）
 * 转发到目标会话。复用 {@link C2CSendMsgHandler#sendC2CMsgDeal} 走与正常发送相同的
 * 入库 + 会话列表更新 + ACK + MQ 推送链路（目标方才能在线收到）。
 *
 * 与 {@link MessageForwardService}（逐条转发）的差异：
 * - 逐条转发：一条 → 一条，原样保留 msgContent/msgFormat
 * - 合并转发：多条 → 一条 msgFormat=11 的合并消息，msgContent 是结构化 JSON
 *
 * 客户端 content 契约（xzll-im-flutter-client/lib/widgets/message_bubble.dart
 * _buildMergeForwardContent）：
 * <pre>
 * {
 *   "title": "聊天记录",
 *   "msgCount": N,
 *   "messages": [
 *     { "nickname": "张三", "content": "你好", "msgId": "...", "fromUserId": "...", "msgFormat": 1, "timestamp": 1234 },
 *     ...
 *   ],
 *   "sourceChatId": "源会话ID"
 * }
 * </pre>
 *
 * 已知待补点（TODO）：
 * - nickname 兜底：当前查不到昵称时用 fromUserId 占位。后续接入更完善的用户信息源
 *   （如 Redis 缓存 / 用户 RPC）时再升级，当前注释留待优化。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class MergeForwardService {

    /** 客户端 MessageType.mergeForward(11) —— 与服务端 MsgFormatEnum 对齐的扩展值 */
    private static final int MSG_FORMAT_MERGE_FORWARD = 11;
    private static final String DEFAULT_TITLE = "聊天记录";

    private final ImC2CMsgRecordMongoRepository mongoRepository;
    private final ImGroupMsgRecordMongoRepository groupRepository;
    private final GroupMemberService groupMemberService;
    private final ImUserMapper imUserMapper;
    private final UserProfileService userProfileService;
    private final SnowflakeIdService snowflakeIdService;
    private final C2CSendMsgHandler c2CSendMsgHandler;
    private final C2CMsgOnlinePushHelper onlinePushHelper;

    /**
     * 执行合并转发（当前仅支持 C2C）。
     *
     * @param request 合并转发请求（sourceChatId / targetChatId / msgIds / userId 必填）
     * @return 新生成的合并消息ID
     * @throws IllegalArgumentException 参数为空 / 源消息不存在 / 转发者不是源或目标会话参与者
     */
    public String mergeForward(MergeForwardRequest request) {
        // 1. 参数校验
        if (request == null
                || StringUtils.isBlank(request.getSourceChatId())
                || StringUtils.isBlank(request.getTargetChatId())
                || request.getMsgIds() == null || request.getMsgIds().isEmpty()
                || StringUtils.isBlank(request.getUserId())) {
            throw new IllegalArgumentException("合并转发参数不完整");
        }

        log.info("[合并转发] 开始 - sourceChatId={}, targetChatId={}, msgCount={}, userId={}",
                request.getSourceChatId(), request.getTargetChatId(),
                request.getMsgIds().size(), request.getUserId());

        // 2. 越权校验：source 支持单聊或群聊；target 必须是单聊（群目标走 GroupForwardService）
        Long forwarderId = parseUserIdOrThrow(request.getUserId());
        boolean sourceIsGroup = ChatIdUtils.isGroupChat(request.getSourceChatId());
        if (sourceIsGroup) {
            String sourceGroupId = ChatIdUtils.extractGroupIdFromChatId(request.getSourceChatId());
            if (!isGroupMember(String.valueOf(forwarderId), sourceGroupId)) {
                throw new IllegalArgumentException("转发者不是源群成员，禁止越权转发");
            }
        } else {
            validateC2CParticipant(request.getSourceChatId(), forwarderId, "源会话");
        }
        ChatIdUtils.ChatIdInfo targetInfo =
                validateC2CParticipant(request.getTargetChatId(), forwarderId, "目标会话");

        // 3. 推导目标会话的另一方（用于走 sendC2CMsgDeal 的 toUserId）
        Long toUserIdLong = targetInfo.getUserId1().equals(forwarderId)
                ? targetInfo.getUserId2()
                : targetInfo.getUserId1();
        String toUserId = String.valueOf(toUserIdLong);

        List<String> msgIdStrs = request.getMsgIds().stream()
                .map(String::valueOf)
                .collect(Collectors.toList());
        // 4. 查询源消息（在源会话范围内按 msgIds 取，避免越权取别的会话的消息）
        List<SourceMsg> sourceMessages;
        if (sourceIsGroup) {
            List<ImGroupMsgRecordMongo> msgs = groupRepository.findByChatIdAndMsgIdIn(
                    request.getSourceChatId(), msgIdStrs);
            sourceMessages = msgs.stream()
                    .map(m -> new SourceMsg(m.getMsgId(), m.getFromUserId(),
                            m.getMsgContent(), m.getMsgFormat(), m.getMsgCreateTime()))
                    .collect(Collectors.toList());
        } else {
            List<ImC2CMsgRecordMongo> msgs = mongoRepository.findByChatIdAndMsgIdIn(
                    request.getSourceChatId(), msgIdStrs);
            sourceMessages = msgs.stream()
                    .map(m -> new SourceMsg(m.getMsgId(), m.getFromUserId(),
                            m.getMsgContent(), m.getMsgFormat(), m.getMsgCreateTime()))
                    .collect(Collectors.toList());
        }
        if (sourceMessages.isEmpty()) {
            throw new IllegalArgumentException("未找到要转发的消息");
        }

        // 5. 批量查发送者昵称（避免每条消息各打一次 DB）
        Set<String> fromUserIds = sourceMessages.stream()
                .map(SourceMsg::fromUserId)
                .filter(StringUtils::isNotBlank)
                .collect(Collectors.toSet());
        Map<String, String> nicknameMap = loadNicknames(fromUserIds);
        // 走查8轮：发言人头像一并带出（预览页不再只显示首字母）
        Map<String, String> avatarMap = loadAvatars(fromUserIds);

        // 6. 按 content 契约构建消息列表（每条必须有 nickname + content）
        List<Map<String, Object>> messageItems = new ArrayList<>(sourceMessages.size());
        for (SourceMsg msg : sourceMessages) {
            Map<String, Object> item = new LinkedHashMap<>();
            item.put("nickname", resolveNickname(msg.fromUserId(), nicknameMap));
            item.put("content", msg.content());
            item.put("msgId", msg.msgId());
            item.put("fromUserId", msg.fromUserId());
            item.put("msgFormat", msg.format());
            item.put("timestamp", msg.createTime());
            String avatar = avatarMap.get(msg.fromUserId());
            if (StringUtils.isNotBlank(avatar)) {
                item.put("avatarUrl", avatar);
            }
            messageItems.add(item);
        }

        Map<String, Object> contentObj = new LinkedHashMap<>();
        contentObj.put("title", DEFAULT_TITLE);
        contentObj.put("msgCount", messageItems.size());
        contentObj.put("messages", messageItems);
        contentObj.put("sourceChatId", request.getSourceChatId());
        String contentJson = JSONUtil.toJsonStr(contentObj);

        // 7. 构造 C2CSendMsgAO，走 sendC2CMsgDeal 完整链路（严禁只 mongoTemplate.insert）
        String newMsgId = snowflakeIdService.generateSimpleMessageId();
        // 必须保留横线：ProtoConverterUtil.uuidStringToBytes 用 UUID.fromString 解析，
        // 无横线 32 位串会抛 Invalid UUID string（转发假失败实锤）
        String clientMsgId = UUID.randomUUID().toString();

        C2CSendMsgAO dto = new C2CSendMsgAO();
        dto.setMsgId(newMsgId);
        dto.setClientMsgId(clientMsgId);
        dto.setFromUserId(request.getUserId());          // 转发者本人成为新消息的发送者
        dto.setToUserId(toUserId);                       // 目标会话的另一方
        dto.setChatId(request.getTargetChatId());
        dto.setMsgContent(contentJson);
        dto.setMsgFormat(MSG_FORMAT_MERGE_FORWARD);      // 11 = 客户端 MessageType.mergeForward
        dto.setMsgCreateTime(System.currentTimeMillis());
        dto.setRetryMsgFlag(0);

        c2CSendMsgHandler.sendC2CMsgDeal(dto);

        // 走查8轮根治：sendC2CMsgDeal 不推接收方（HTTP 入口绕过 im-connect），
        // 在线 gRPC 推 + 离线补投（原「只 insert 不推送」缺陷）
        boolean online = onlinePushHelper.pushOrOffline(
                clientMsgId, newMsgId, request.getUserId(), toUserId,
                request.getTargetChatId(), contentJson, MSG_FORMAT_MERGE_FORWARD, dto.getMsgCreateTime());

        log.info("[合并转发] 完成 - sourceChatId={}, targetChatId={}, newMsgId={}, forwardCount={}, online={}",
                request.getSourceChatId(), request.getTargetChatId(), newMsgId, messageItems.size(), online);

        return newMsgId;
    }

    /** 校验 chatId 是单聊 + 转发者是参与者；返回解析后的 ChatIdInfo 供调用方推导对方 ID */
    private ChatIdUtils.ChatIdInfo validateC2CParticipant(String chatId, Long userId, String label) {
        ChatIdUtils.ChatIdInfo info = ChatIdUtils.parseChatId(chatId);
        if (!ImConstant.ChatType.C2C.equals(info.getChatType())) {
            throw new IllegalArgumentException(label + "不是单聊会话: " + chatId);
        }
        if (!userId.equals(info.getUserId1()) && !userId.equals(info.getUserId2())) {
            throw new IllegalArgumentException("转发者不是" + label + "参与者，禁止越权转发");
        }
        return info;
    }

    private Long parseUserIdOrThrow(String userId) {
        try {
            return Long.parseLong(userId);
        } catch (NumberFormatException e) {
            throw new IllegalArgumentException("非法的 userId: " + userId);
        }
    }

    /** 校验转发者是源群成员 */
    private boolean isGroupMember(String userId, String groupId) {
        try {
            return groupMemberService.selectGroupIdsByUserId(userId).contains(groupId);
        } catch (Exception e) {
            log.error("[合并转发] 校验源群成员失败 - userId:{}, groupId:{}", userId, groupId, e);
            return false;
        }
    }

    /** 源消息快照（C2C 与群消息统一映射，构建合并 content 用） */
    private record SourceMsg(
            String msgId,
            String fromUserId,
            String content,
            Integer format,
            Long createTime) {
    }

    /** 批量查询昵称：优先 userFullName，其次 userName，都没查到则由调用方兜底 */
    private Map<String, String> loadNicknames(Set<String> userIds) {
        if (userIds == null || userIds.isEmpty()) {
            return Collections.emptyMap();
        }
        List<ImUserDO> users = imUserMapper.selectList(
                Wrappers.lambdaQuery(ImUserDO.class).in(ImUserDO::getUserId, userIds));
        if (users == null || users.isEmpty()) {
            return Collections.emptyMap();
        }
        Map<String, String> map = new HashMap<>(users.size());
        for (ImUserDO u : users) {
            String name = StringUtils.isNotBlank(u.getUserFullName())
                    ? u.getUserFullName()
                    : u.getUserName();
            map.put(u.getUserId(), name != null ? name : "");
        }
        return map;
    }

    /** 批量查询头像（走查8轮：合并转发预览页发言人显示真实头像） */
    private Map<String, String> loadAvatars(Set<String> userIds) {
        if (userIds == null || userIds.isEmpty()) {
            return Collections.emptyMap();
        }
        List<ImUserDO> users = imUserMapper.selectList(
                Wrappers.lambdaQuery(ImUserDO.class).in(ImUserDO::getUserId, userIds));
        if (users == null || users.isEmpty()) {
            return Collections.emptyMap();
        }
        Map<String, String> map = new HashMap<>(users.size());
        for (ImUserDO u : users) {
            if (StringUtils.isNotBlank(u.getHeadImage())) {
                // CH7W-050：必须下发网关白名单短码格式的完整 URL——裸相对路径
                // 客户端直拼文件接口会被鉴权拦截（HTTP 200 + JSON code=-13），预览页头像必挂
                String url = userProfileService.buildAvatarAccessUrl(u.getHeadImage());
                if (StringUtils.isNotBlank(url)) {
                    map.put(u.getUserId(), url);
                }
            }
        }
        return map;
    }

    /** 解析昵称：用户表查到 → 用昵称；查不到 → TODO 兜底用 fromUserId（待接更完善的用户信息源时升级） */
    private String resolveNickname(String userId, Map<String, String> nicknameMap) {
        if (StringUtils.isBlank(userId)) {
            return "";
        }
        String name = nicknameMap.get(userId);
        return StringUtils.isNotBlank(name) ? name : userId;
    }
}
