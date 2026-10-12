package com.xzll.business.service;

import com.xzll.business.dto.request.ChatHistoryQueryDTO;
import com.xzll.business.dto.response.ChatHistoryResponseDTO;
import com.xzll.business.entity.es.ImC2CMsgRecordES;
import com.xzll.business.entity.mysql.ImC2CMsgRecord;
import com.xzll.common.pojo.request.C2COffLineMsgAO;
import com.xzll.common.pojo.request.C2CReceivedMsgAckAO;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.common.pojo.request.C2CWithdrawMsgAO;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;

import java.util.List;
import java.util.Map;

/**
 * @Author: hzz
 * @Date: 2024/12/20
 * @Description: C2C消息记录存储服务接口
 *
 * 功能说明：
 * - 定义消息保存、状态更新、查询等操作
 * - 支持MongoDB存储实现
 */
public interface ImC2CMsgRecordService {

    /**
     * 保存C2C消息（ch08批B1(R03)：幂等插入三态）
     *
     * @param dto 消息数据
     * @return INSERTED=本次首次插入；ALREADY_EXISTS=文档已存在（幂等重复）；FAILED=持久化失败（调用方须抛 MsgPersistFailedException 转重试）
     */
    C2CSaveResult saveC2CMsg(C2CSendMsgAO dto);

    /**
     * ch08 v21：批量幂等落库（insertMany）。
     * - unordered insertMany 一轮网络调用落整批；已存在（_id/clientMsgId 命中）→ ALREADY_EXISTS；
     * - 批内同 msgId 去重（保留首条）；- 任何异常降级为逐条 saveC2CMsg（tri-state 精确）。
     * 返回结果列表与入参顺序对齐。
     */
    com.xzll.business.dto.C2CBatchSaveResult saveC2CMsgBatch(java.util.List<C2CSendMsgAO> dtos);

    /**
     * 更新消息离线状态
     *
     * @param dto 离线消息数据
     * @return 更新是否成功
     */
    boolean updateC2CMsgOffLineStatus(C2COffLineMsgAO dto);

    /**
     * 更新消息接收状态
     *
     * @param dto 接收确认消息数据
     * @return 更新是否成功
     */
    boolean updateC2CMsgReceivedStatus(C2CReceivedMsgAckAO dto);

    /**
     * v22：批量更新送达状态——一次存在性查询 + 一次 bulkWrite 替代逐条 updateFirst。
     * 背景：10K/s dack 场景下每 ack 一次网络往返，把 8 个消费队列线程占满，是
     * "消费追不上生产"的第二大成分（第一大=insert 小批量，pullBatchSize 已调大）。
     * 语义对齐单条版：终态守卫（已读/已撤回不覆盖）保留；守卫拦截按成功处理。
     *
     * @param dtos 同一批量事件内的 ack 列表
     * @return 未落库（消息尚未 insert）的 ack 列表——调用方延迟重试/孤儿丢弃
     */
    java.util.List<C2CReceivedMsgAckAO> batchUpdateC2CMsgReceivedStatus(java.util.List<C2CReceivedMsgAckAO> dtos);

    /**
     * 更新消息撤回状态
     *
     * @param dto 撤回消息数据
     * @return 更新是否成功
     */
    boolean updateC2CMsgWithdrawStatus(C2CWithdrawMsgAO dto);

    /**
     * 根据消息ID查询消息记录
     *
     * @param chatId 会话ID（分片键）
     * @param msgId 消息ID
     * @return 消息记录
     */
    ImC2CMsgRecord getMessageByMsgId(String chatId, String msgId);

    /**
     * 批量查询最后一条消息记录
     *
     * @param chatMsgIds 会话ID和消息ID的映射
     * @return 会话ID到最后一条消息的映射
     */
    Map<String, ImC2CMsgRecord> batchGetLastMessages(Map<String, String> chatMsgIds);

    /**
     * 批量查询每个会话的最后一条消息记录
     *
     * @param chatIds 会话ID列表
     * @return 会话ID到最后一条消息的映射
     */
    Map<String, ImC2CMsgRecord> batchGetLastMessagesByChatIds(List<String> chatIds);

    /**
     * 批量查询消息记录
     *
     * @param rowKeys 文档ID列表（格式：chatId_msgId）
     * @return 文档ID到消息记录的映射
     */
    Map<String, ImC2CMsgRecord> batchGetMessages(List<String> rowKeys);

    /**
     * 查询聊天历史记录
     *
     * @param queryDTO 查询条件
     * @return 聊天历史记录
     */
    ChatHistoryResponseDTO queryChatHistory(ChatHistoryQueryDTO queryDTO);

    // ==================== 新增：分页查询方法（支持ES实体格式） ====================

    /**
     * 根据会话ID查询消息（分页）
     *
     * @param chatId  会话ID
     * @param pageable 分页参数
     * @return 分页结果
     */
    Page<ImC2CMsgRecordES> queryByChatId(String chatId, Pageable pageable);

    /**
     * 根据发送者ID查询消息（分页）
     *
     * @param fromUserId 发送者ID
     * @param pageable   分页参数
     * @return 分页结果
     */
    Page<ImC2CMsgRecordES> queryByFromUserId(String fromUserId, Pageable pageable);

    /**
     * 根据接收者ID查询消息（分页）
     *
     * @param toUserId 接收者ID
     * @param pageable 分页参数
     * @return 分页结果
     */
    Page<ImC2CMsgRecordES> queryByToUserId(String toUserId, Pageable pageable);

    /**
     * 根据消息内容查询（分页）
     * SEC-11: participantUserId=当前登录用户，参与者 OR 谓词进查询条件（fromUserId=me OR toUserId=me）
     *
     * @param content           消息内容
     * @param participantUserId 当前登录用户（会话参与方限定）
     * @param pageable          分页参数
     * @return 分页结果
     */
    Page<ImC2CMsgRecordES> queryByContent(String content, String participantUserId, Pageable pageable);

    /**
     * 根据会话ID和内容查询（分页）
     *
     * @param chatId  会话ID
     * @param content 消息内容
     * @param pageable 分页参数
     * @return 分页结果
     */
    Page<ImC2CMsgRecordES> queryByChatIdAndContent(String chatId, String content, Pageable pageable);

    /**
     * 根据时间范围查询（分页）
     *
     * @param chatId    会话ID
     * @param startTime 开始时间
     * @param endTime   结束时间
     * @param pageable  分页参数
     * @return 分页结果
     */
    Page<ImC2CMsgRecordES> queryByTimeRange(String chatId, Long startTime, Long endTime, Pageable pageable);

    /**
     * 根据消息状态查询（分页）
     *
     * @param chatId    会话ID
     * @param msgStatus 消息状态
     * @param pageable  分页参数
     * @return 分页结果
     */
    Page<ImC2CMsgRecordES> queryByMsgStatus(String chatId, Integer msgStatus, Pageable pageable);

    /**
     * 复合查询（分页）
     *
     * @param chatId     会话ID（可选）
     * @param fromUserId 发送者ID（可选）
     * @param toUserId   接收者ID（可选）
     * @param content    消息内容（可选）
     * @param msgStatus  消息状态（可选）
     * @param startTime  开始时间（可选）
     * @param endTime    结束时间（可选）
     * @param pageable   分页参数
     * @return 分页结果
     */
    Page<ImC2CMsgRecordES> queryComplex(String chatId, String fromUserId, String toUserId,
                                         String content, Integer msgStatus, Long startTime, Long endTime,
                                         String participantUserId, Pageable pageable);

    /**
     * 水位线批量更新已读状态：将 chatId 下 msgId <= lastReadMsgId 的所有未读消息标记为已读
     *
     * @param chatId        会话ID
     * @param lastReadMsgId 最后已读消息ID（雪花ID）
     * @return 更新的记录数
     */
    long batchUpdateReadStatus(String chatId, String lastReadMsgId);
}
