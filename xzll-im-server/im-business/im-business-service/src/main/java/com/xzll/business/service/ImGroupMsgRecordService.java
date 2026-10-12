package com.xzll.business.service;

import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.common.pojo.request.GroupAckMsgAO;
import com.xzll.common.pojo.request.GroupSendMsgAO;
import com.xzll.common.pojo.request.GroupWithdrawMsgAO;

import java.util.List;
import java.util.Map;

/**
 * @Author: hzz
 * @Date: 2026/04/28
 * @Description: 群聊消息记录存储服务接口
 */
public interface ImGroupMsgRecordService {

    /**
     * ch08批B1审查(P1-7)：群消息保存幂等三态（与 C2C saveC2CMsg 同语义）——
     * INSERTED=首次插入；ALREADY_EXISTS=已存在（消费方跳过离线扇出等副作用）；FAILED=持久化失败。
     */
    com.xzll.business.service.C2CSaveResult saveGroupMsg(GroupSendMsgAO dto);

    boolean updateGroupMsgAckStatus(GroupAckMsgAO ackMsgAO);

    boolean updateGroupMsgWithdrawStatus(GroupWithdrawMsgAO withdrawMsgAO);

    ImGroupMsgRecordMongo getGroupMessageByMsgId(String chatId, String msgId);

    Map<String, ImGroupMsgRecordMongo> batchGetLastMessages(Map<String, String> chatMsgIds);

    Map<String, ImGroupMsgRecordMongo> batchGetLastMessagesByChatIds(List<String> chatIds);

    Map<String, Object> queryGroupChatHistory(String chatId, String lastMsgId, int pageSize, String userId, Boolean reverse);

    /**
     * 同上，附加清空水位过滤（走查 7 轮）：clearAfterTime 非空时只返回 msgCreateTime > clearAfterTime 的消息
     */
    default Map<String, Object> queryGroupChatHistory(String chatId, String lastMsgId, int pageSize, String userId, Boolean reverse, Long clearAfterTime) {
        return queryGroupChatHistory(chatId, lastMsgId, pageSize, userId, reverse);
    }

    /**
     * 同上，附 includeAnchor：分页游标默认严格排除锚点本身；引用/收藏跳转场景
     * 客户端可能没有锚点副本（助手引用只有 msgId），includeAnchor=true 时把锚点
     * 消息补进本页头部，使目标消息能进列表被定位（清空水位同样约束锚点）。
     */
    default Map<String, Object> queryGroupChatHistory(String chatId, String lastMsgId, int pageSize, String userId, Boolean reverse, Long clearAfterTime, boolean includeAnchor) {
        return queryGroupChatHistory(chatId, lastMsgId, pageSize, userId, reverse, clearAfterTime);
    }

    /**
     * 查被某次群已读覆盖的消息作者列表（A1 实时已读推送目标）。
     *
     * @param groupId        群ID
     * @param lastReadMsgId  已读水位线（msgId <= lastReadMsgId 视为被覆盖）
     * @param excludeUserId  排除的 userId（阅读者本人）
     * @return 作者 userId 列表（不含系统消息作者）
     */
    List<String> findCoveredSenders(String groupId, long lastReadMsgId, String excludeUserId);

    /**
     * 群已读增量查询：按 msgId 数值区间取消息（升序，排除系统消息）。
     *
     * @param chatId    群聊 chatId（100-2-groupId）
     * @param fromMsgId 区间下界（含）
     * @param toMsgId   区间上界（含）
     * @param limit     最大条数（内部查 limit+1 判断截断）
     * @return {messages: [ImGroupMsgRecordMongo...], hasMore: boolean}
     */
    Map<String, Object> queryGroupReadCountMessages(String chatId, String fromMsgId, String toMsgId, int limit);
}
