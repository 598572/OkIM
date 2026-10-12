package com.xzll.business.service.impl;

import cn.hutool.json.JSONUtil;
import com.xzll.business.dto.request.ChatHistoryQueryDTO;
import com.xzll.business.dto.response.ChatHistoryResponseDTO;
import com.xzll.business.entity.es.ImC2CMsgRecordES;
import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.entity.mysql.ImC2CMsgRecord;
import com.xzll.business.repository.ImC2CMsgRecordMongoRepository;
import com.xzll.business.service.C2CSaveResult;
import com.xzll.business.service.ImC2CMsgRecordService;
import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.constant.MsgStatusEnum;
import com.xzll.common.constant.MsgFormatEnum;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.common.pojo.request.C2COffLineMsgAO;
import com.xzll.common.pojo.request.C2CReceivedMsgAckAO;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import com.xzll.common.pojo.request.C2CWithdrawMsgAO;
import lombok.extern.slf4j.Slf4j;
import org.apache.commons.lang3.StringUtils;
import org.bson.Document;
import org.springframework.data.domain.PageRequest;
import org.springframework.data.domain.Pageable;
import org.springframework.data.domain.Sort;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.BasicQuery;
import org.springframework.data.mongodb.core.query.Criteria;
import org.springframework.data.mongodb.core.query.Query;
import org.springframework.data.mongodb.core.query.Update;
import org.springframework.stereotype.Service;

import jakarta.annotation.Resource;
import java.util.*;
import java.util.regex.Pattern;
import java.util.stream.Collectors;

import static com.xzll.common.constant.ImConstant.*;
import static com.xzll.common.constant.ImConstant.TopicConstant.XZLL_DATA_SYNC_TOPIC;

/**
 * @Author: hzz
 * @Date: 2024/12/20
 * @Description: C2C消息记录 MongoDB 服务实现
 * 
 * 功能说明：
 * - 使用 MongoDB 存储消息
 * - 支持消息保存、状态更新、查询等操作
 * - 分片键: chatId（哈希分片）
 */
@Service
@Slf4j
public class ImC2CMsgRecordMongoServiceImpl implements ImC2CMsgRecordService {

    /**
     * v44：ES 数据同步旁路开关（nacos im.business.datasync.enabled，默认 true 保持产品行为不变）。
     * 压测环境置 false：每条消息 1-2 次同步发布使 broker 写负载翻倍（消息+同步事件 ≈30K/s > 裸基准 21K/s），
     * 是消费封顶 ~11.6K/s 的元凶。ES 索引不在单聊发送链路（S1）验证范围。
     */
    @org.springframework.beans.factory.annotation.Value("${im.business.datasync.enabled:true}")
    private boolean dataSyncEnabled;

    @Resource
    private ImC2CMsgRecordMongoRepository mongoRepository;

    @Resource
    private MongoTemplate mongoTemplate;

    @Resource
    private RocketMqProducerWrap rocketMqProducerWrap;

    @Resource
    private com.xzll.business.service.impl.ChatReadWatermarkService chatReadWatermarkService;

    /**
     * 保存C2C消息（ch08批B1(R03)：幂等插入）
     *
     * 流程：
     * 1. 校验分片键（chatId）非空
     * 2. 按接收方已读水位决定初始 msgStatus（"已读先于插入"不漏标）
     * 3. mongoTemplate.insert 原子创建：_id=chatId_msgId 已存在 → DuplicateKey → ALREADY_EXISTS
     *    （修复前 mongoRepository.save 按 _id 整文档 upsert，迟到插入会把已读/已撤回文档重置回初始态）
     * 4. data-sync 异步旁路照常发送（ES 按消息 upsert 幂等，补发无害且闭合"插入成功但崩溃未发同步"窗口）
     */
    /**
     * ch08 v21：批量幂等落库。
     * 流程：批内 msgId 去重 → 水位/校验预构建 → _id 批量存在预检（findAllById）→
     * unordered insertMany 一轮网络调用 → 任何异常降级为逐条 saveC2CMsg（tri-state 精确）。
     * ES data-sync：仅对确认"本次插入"的条目发送（重放不抹 ES 终态，批B1审查P1-6 同源）。
     */
    @Override
    public com.xzll.business.dto.C2CBatchSaveResult saveC2CMsgBatch(java.util.List<C2CSendMsgAO> dtos) {
        java.util.List<C2CSaveResult> results =
                new java.util.ArrayList<>(java.util.Collections.nCopies(dtos.size(), (C2CSaveResult) null));
        java.util.Map<String, Integer> firstIdxById = new java.util.LinkedHashMap<>();
        java.util.Map<Integer, ImC2CMsgRecordMongo> entityByIndex = new java.util.LinkedHashMap<>();
        java.util.List<C2CSendMsgAO> failed = new java.util.ArrayList<>();
        java.util.List<C2CSendMsgAO> firstInsertDtos = new java.util.ArrayList<>();
        // v22c：已读水位批量预取（原逐条 Redis 往返 500/批 ≈ 150ms，见 ChatReadWatermarkService.getWatermarks）
        java.util.Set<String> wmPairs = new java.util.LinkedHashSet<>();
        long __segWatermark = com.xzll.business.metrics.C2CConsumeMetrics.segStart();
        boolean __segWatermarkOn = false;

        for (int i = 0; i < dtos.size(); i++) {
            C2CSendMsgAO dto = dtos.get(i);
            if (StringUtils.isBlank(dto.getChatId())) {
                log.error("批量保存C2C消息失败：分片键chatId不能为空, msgId={}", dto.getMsgId());
                continue; // 保持 FAILED
            }
            try {
                validateMsgContent(dto);
            } catch (Exception e) {
                log.error("批量保存C2C消息内容校验失败, msgId: {}", dto.getMsgId(), e);
                continue; // 保持 FAILED
            }
            ImC2CMsgRecordMongo entity = convertToMongoEntity(dto);
            if (dto.getMsgId() != null && dto.getToUserId() != null) {
                wmPairs.add(dto.getChatId() + "\u0001" + dto.getToUserId());
            }
            String id = entity.getId();
            if (firstIdxById.containsKey(id)) {
                results.set(i, C2CSaveResult.ALREADY_EXISTS); // 批内同 msgId：保留首条
                continue;
            }
            firstIdxById.put(id, i);
            entityByIndex.put(i, entity);
        }

        // v22c：批后一次预取全部会话水位，再逐条应用（语义与逐条 applyReadWatermark 一致）
        if (!wmPairs.isEmpty() && !entityByIndex.isEmpty()) {
            __segWatermarkOn = true;
            java.util.Map<String, Long> wmMap = chatReadWatermarkService.getWatermarks(wmPairs);
            com.xzll.business.metrics.C2CConsumeMetrics.segEnd("watermark", __segWatermark);
            if (!wmMap.isEmpty()) {
                for (java.util.Map.Entry<Integer, ImC2CMsgRecordMongo> en : entityByIndex.entrySet()) {
                    C2CSendMsgAO dto = dtos.get(en.getKey());
                    Long wm = (dto.getMsgId() == null || dto.getToUserId() == null) ? null
                            : wmMap.get(dto.getChatId() + "\u0001" + dto.getToUserId());
                    if (wm != null && wm > 0) {
                        try {
                            if (Long.parseLong(dto.getMsgId()) <= wm) {
                                en.getValue().setMsgStatus(MsgStatusEnum.MsgStatus.READED.getCode());
                            }
                        } catch (NumberFormatException ignored) {
                            // 非雪花 msgId 不参与水位比较
                        }
                    }
                }
            }
        }

        // clientMsgId 维度幂等预检：v22 改为单次 IN 查询（走 idx_clientMsgId_chat_from 覆盖索引），
        // Java 侧复核三元组。原实现是 N 分支 $or（每分支 chatId+fromUserId+clientMsgId），
        // 实测 500 分支 374ms/批（32 分支 40ms）——批量放大后成为 insert 路径最大单项开销；
        // IN 版实测 7ms/批（53×）。clientMsgId 是 UUID，跨会话碰撞概率可忽略，复核仅为语义兜底。
        if (!entityByIndex.isEmpty()) {
            long __segDup = com.xzll.business.metrics.C2CConsumeMetrics.segStart();
            java.util.Map<String, Integer> idxByTriple = new java.util.HashMap<>(entityByIndex.size() * 2);
            java.util.List<String> clientMsgIds = new java.util.ArrayList<>(entityByIndex.size());
            for (java.util.Map.Entry<Integer, ImC2CMsgRecordMongo> en : entityByIndex.entrySet()) {
                ImC2CMsgRecordMongo e = en.getValue();
                idxByTriple.put(e.getChatId() + "\u0001" + e.getFromUserId() + "\u0001" + e.getClientMsgId(),
                        en.getKey());
                clientMsgIds.add(e.getClientMsgId());
            }
            Query dupQuery = new Query(Criteria.where("clientMsgId").in(clientMsgIds));
            dupQuery.fields().include("clientMsgId").include("chatId").include("fromUserId");
            for (ImC2CMsgRecordMongo doc : mongoTemplate.find(dupQuery, ImC2CMsgRecordMongo.class)) {
                Integer idx = idxByTriple.get(doc.getChatId() + "\u0001" + doc.getFromUserId() + "\u0001"
                        + doc.getClientMsgId());
                if (idx != null) {
                    results.set(idx, C2CSaveResult.ALREADY_EXISTS);
                    entityByIndex.remove(idx);
                }
            }
            com.xzll.business.metrics.C2CConsumeMetrics.segEnd("dupPrecheck", __segDup);
        }

        // unordered insertMany：一轮网络调用落整批
        long __segInsert = com.xzll.business.metrics.C2CConsumeMetrics.segStart();
        long __segSync = 0; boolean __segSyncOn = false;
        if (!entityByIndex.isEmpty()) {
            try {
                org.springframework.data.mongodb.core.BulkOperations ops =
                        mongoTemplate.bulkOps(org.springframework.data.mongodb.core.BulkOperations.BulkMode.UNORDERED,
                                ImC2CMsgRecordMongo.class);
                for (ImC2CMsgRecordMongo e : entityByIndex.values()) {
                    ops.insert(e);
                }
                // v33 事故：BulkOperations.insert() 仅入内存缓冲，execute() 才是真正的一轮网络落库调用；
                // 缺失时零落库且无任何异常（结果仍标 INSERTED）。insertedCount 计入 C2CConsumeMetrics 作落库核对证据。
                com.mongodb.bulk.BulkWriteResult bulkResult = ops.execute();
                com.xzll.business.metrics.C2CConsumeMetrics.recordInserted(bulkResult.getInsertedCount());
                com.xzll.business.metrics.C2CConsumeMetrics.segEnd("insertMany", __segInsert);
                __segSync = com.xzll.business.metrics.C2CConsumeMetrics.segStart(); __segSyncOn = true;
                for (java.util.Map.Entry<Integer, ImC2CMsgRecordMongo> en : entityByIndex.entrySet()) {
                    results.set(en.getKey(), C2CSaveResult.INSERTED);
                    sendToRocketMQ(dtos.get(en.getKey()));
                    firstInsertDtos.add(dtos.get(en.getKey()));
                }
                com.xzll.business.metrics.C2CConsumeMetrics.segEnd("syncSend", __segSync);
            } catch (Exception e) {
                // 降级逐条幂等落库（tri-state 精确；与单条路径的竞态语义一致）
                log.warn("批量插入异常({})，降级逐条幂等落库 - {}", entityByIndex.size(), e.getMessage());
                for (java.util.Map.Entry<Integer, ImC2CMsgRecordMongo> en : entityByIndex.entrySet()) {
                    C2CSaveResult r = saveC2CMsg(dtos.get(en.getKey()));
                    results.set(en.getKey(), r);
                    if (r == C2CSaveResult.INSERTED) {
                        firstInsertDtos.add(dtos.get(en.getKey()));
                    }
                }
            }
        }

        for (int i = 0; i < dtos.size(); i++) {
            if (results.get(i) == null) {
                results.set(i, C2CSaveResult.FAILED);
                failed.add(dtos.get(i));
            } else if (results.get(i) == C2CSaveResult.FAILED) {
                failed.add(dtos.get(i));
            }
        }
        return new com.xzll.business.dto.C2CBatchSaveResult(results, firstInsertDtos, failed);
    }

    /** ch08 v21：已读水位落终态（自单条路径抽取，批量/单条共用） */
    private void applyReadWatermark(C2CSendMsgAO dto, ImC2CMsgRecordMongo mongoEntity) {
        // ch08批B1(R03)：接收方已读水位先于插入到达时，插入即落已读终态。
        // 水位值域为 msgId（雪花），比较必须用 msgId（数值序），不能用 msgCreateTime（毫秒，量级差 6 个数量级）
        if (dto.getMsgId() != null) {
            try {
                long wm = chatReadWatermarkService.getWatermark(dto.getChatId(), dto.getToUserId());
                if (wm > 0 && Long.parseLong(dto.getMsgId()) <= wm) {
                    mongoEntity.setMsgStatus(MsgStatusEnum.MsgStatus.READED.getCode());
                    log.debug("消息插入按已读水位落终态: chatId={}, msgId={}, watermark={}",
                            dto.getChatId(), dto.getMsgId(), wm);
                }
            } catch (NumberFormatException ignored) {
                // 非雪花 msgId 不参与水位比较
            }
        }
    }

    @Override
    public C2CSaveResult saveC2CMsg(C2CSendMsgAO dto) {
        // 分片键非空校验（重要！）
        if (StringUtils.isBlank(dto.getChatId())) {
            log.error("保存C2C消息失败：分片键chatId不能为空, msgId={}", dto.getMsgId());
            return C2CSaveResult.FAILED;
        }

        // 消息内容格式校验：非文本消息需校验内容为合法 JSON
        validateMsgContent(dto);

        // ch08批A(P01)：保存链路逐条日志降 DEBUG（错误/失败仍 INFO 以上）
        log.debug("保存C2C消息到MongoDB: chatId={}, msgId={}, format={}", dto.getChatId(), dto.getMsgId(), dto.getMsgFormat());

        try {
            // ch08批C：clientMsgId 维度幂等兜底——同 clientMsgId 重发（含换新 msgId 的重发）不产生第二条可见消息
            if (StringUtils.isNotBlank(dto.getClientMsgId())) {
                Query dupQuery = new Query(Criteria.where("chatId").is(dto.getChatId())
                        .and("fromUserId").is(dto.getFromUserId())
                        .and("clientMsgId").is(dto.getClientMsgId()));
                if (mongoTemplate.exists(dupQuery, ImC2CMsgRecordMongo.class)) {
                    log.debug("C2C消息 clientMsgId 已存在（重发幂等）: chatId={}, clientMsgId={}",
                        dto.getChatId(), dto.getClientMsgId());
                    return C2CSaveResult.ALREADY_EXISTS;
                }
            }

            // 转换为 MongoDB 实体
            ImC2CMsgRecordMongo mongoEntity = convertToMongoEntity(dto);

            applyReadWatermark(dto, mongoEntity);

            // 原子插入：存在同 _id 文档时 DuplicateKey → 幂等重复，绝不覆盖既有终态
            mongoTemplate.insert(mongoEntity);
            com.xzll.business.metrics.C2CConsumeMetrics.recordInserted(1);

            log.debug("C2C消息保存到MongoDB成功: chatId={}, msgId={}", dto.getChatId(), dto.getMsgId());

            // 发送到RocketMQ进行数据同步（ES同步，幂等可重发）
            sendToRocketMQ(dto);

            return C2CSaveResult.INSERTED;
        } catch (org.springframework.dao.DuplicateKeyException e) {
            log.debug("C2C消息已存在（幂等重复消费）: chatId={}, msgId={}", dto.getChatId(), dto.getMsgId());
            // ch08批B1审查(P1-6)：重复消费不补发 data-sync——ES 消费端是 IndexRequest 整文档替换，
            // 重放 SAVE 会用初始 msgStatus 抹掉 ES 侧终态（Mongo 幂等 ≠ ES 幂等）
            return C2CSaveResult.ALREADY_EXISTS;
        } catch (Exception e) {
            log.error("保存C2C消息到MongoDB失败: chatId={}, msgId={}", dto.getChatId(), dto.getMsgId(), e);
            return C2CSaveResult.FAILED;
        }
    }

    /**
     * 更新消息离线状态
     * 
     * 分片说明：chatId是分片键，更新操作会路由到正确的分片
     */
    @Override
    public boolean updateC2CMsgOffLineStatus(C2COffLineMsgAO dto) {
        if (StringUtils.isBlank(dto.getChatId())) {
            log.error("更新离线状态失败：分片键chatId不能为空, msgId={}", dto.getMsgId());
            return false;
        }
        log.debug("更新C2C消息离线状态: chatId={}, msgId={}", dto.getChatId(), dto.getMsgId());
        
        try {
            String documentId = dto.getChatId() + "_" + dto.getMsgId();

            // CAS守卫：已撤回(withdrawFlag=1)的消息禁止被离线状态覆盖回 msgStatus=2，避免 {msgStatus:2, withdrawFlag:1} 不一致
            // ch08批B1审查(P1-5)：补 READED 单调守卫——迟到重试的离线事件不得把已读(4)打回离线(2)
            Query query = new Query(Criteria.where("_id").is(documentId)
                    .and("withdrawFlag").ne(1)
                    .and("msgStatus").lt(MsgStatusEnum.MsgStatus.READED.getCode()));
            Update update = new Update()
                    .set("msgStatus", dto.getMsgStatus())
                    .set("updateTime", new Date());

            // 并发消费守卫：状态更新事件可能先于插入事件被消费。0 命中时进程内短暂自旋等待插入落地；
            // 自旋耗尽仍不存在才抛 MsgNotInsertedException（消费包装器转 RECONSUME_LATER 兜底）。
            // 0 命中但文档存在 = 已撤回被 CAS 跳过（正确语义，照常返回 true）。
            com.mongodb.client.result.UpdateResult result = mongoTemplate.updateFirst(query, update, ImC2CMsgRecordMongo.class);
            if (result.getMatchedCount() == 0) {
                for (int i = 0; i < 10; i++) {
                    Thread.sleep(50);
                    result = mongoTemplate.updateFirst(query, update, ImC2CMsgRecordMongo.class);
                    if (result.getMatchedCount() > 0 || mongoTemplate.exists(
                            new Query(Criteria.where("_id").is(documentId).and("withdrawFlag").ne(1)), ImC2CMsgRecordMongo.class)) {
                        break;
                    }
                }
                if (result.getMatchedCount() == 0 && !mongoTemplate.exists(
                        new Query(Criteria.where("_id").is(documentId)), ImC2CMsgRecordMongo.class)) {
                    throw new com.xzll.business.exception.MsgNotInsertedException(
                            "消息尚未落库，离线状态更新待重试: chatId=" + dto.getChatId() + ", msgId=" + dto.getMsgId());
                }
            }

            log.debug("C2C消息离线状态更新成功: chatId={}, msgId={}, status={}",
                    dto.getChatId(), dto.getMsgId(), dto.getMsgStatus());

            // 发送数据同步消息
            sendDataSyncMessage(OPERATION_TYPE_UPDATE_STATUS, dto.getChatId(), dto.getMsgId(), dto);

            return true;
        } catch (com.xzll.business.exception.MsgNotInsertedException e) {
            // 可重试异常向上传播（消费包装器转 RECONSUME_LATER），不被吞掉
            throw e;
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            log.error("更新C2C消息离线状态被中断: chatId={}, msgId={}", dto.getChatId(), dto.getMsgId());
            return false;
        } catch (Exception e) {
            log.error("更新C2C消息离线状态失败: chatId={}, msgId={}", dto.getChatId(), dto.getMsgId(), e);
            return false;
        }
    }

    /**
     * 更新消息接收状态
     * 
     * 分片说明：chatId是分片键，更新操作会路由到正确的分片
     */
    @Override
    public boolean updateC2CMsgReceivedStatus(C2CReceivedMsgAckAO dto) {
        if (StringUtils.isBlank(dto.getChatId())) {
            log.error("更新接收状态失败：分片键chatId不能为空, msgId={}", dto.getMsgId());
            return false;
        }
        // ch08批A(P01)：送达状态更新逐条日志降 DEBUG
        log.debug("更新C2C消息接收状态: chatId={}, msgId={}", dto.getChatId(), dto.getMsgId());
        
        try {
            String documentId = dto.getChatId() + "_" + dto.getMsgId();

            // ch08批B1(R03)：单调状态守卫——送达确认不得覆盖已读(4)/已撤回(withdrawFlag=1)终态。
            // 0 命中但文档存在 = 守卫拦下（状态已到/超过请求值），按成功返回（SDK 侧 DB 单调守卫兜底，无需再推送）。
            Query query = new Query(Criteria.where("_id").is(documentId)
                    .and("msgStatus").lt(MsgStatusEnum.MsgStatus.READED.getCode())
                    .and("withdrawFlag").ne(MsgStatusEnum.MsgWithdrawStatus.YES.getCode()));
            Update update = new Update()
                    .set("msgStatus", dto.getMsgStatus())
                    .set("updateTime", new Date());

            com.mongodb.client.result.UpdateResult result = mongoTemplate.updateFirst(query, update, ImC2CMsgRecordMongo.class);
            // 并发消费守卫：更新事件可能先于插入事件被消费。ch08压力(2026-09-13)：dack 是热路径——
            // 早期版本在此 10×50ms 自旋等插入，2000/s 早到 dack 把消费线程全部占死 → SEND 事件饿死
            // → insert 停摆 → 更多 dack miss 的级联雪崩（v3 轮实测 79 万孤儿）。现改：0 命中即查一次
            // 存在性区分"守卫拦截"与"未落库"，未落库立刻抛 MsgNotInsertedException，由消费层延迟重发
            // 异步修复，线程零阻塞。
            if (result.getMatchedCount() == 0) {
                if (!mongoTemplate.exists(new Query(Criteria.where("_id").is(documentId)), ImC2CMsgRecordMongo.class)) {
                    throw new com.xzll.business.exception.MsgNotInsertedException(
                            "消息尚未落库，状态更新待重试: chatId=" + dto.getChatId() + ", msgId=" + dto.getMsgId());
                }
                // 文档存在但 updateFirst 0 命中 = 终态守卫拦下（已读/已撤回）——单调语义，按成功返回
                log.debug("送达状态更新被终态守卫拦下（已读/已撤回），保持终态: chatId={}, msgId={}, 请求状态={}",
                    dto.getChatId(), dto.getMsgId(), dto.getMsgStatus());
                return true;
            }

            log.debug("C2C消息接收状态更新成功: chatId={}, msgId={}, status={}",
                    dto.getChatId(), dto.getMsgId(), dto.getMsgStatus());

            // 发送数据同步消息
            sendDataSyncMessage(OPERATION_TYPE_UPDATE_STATUS, dto.getChatId(), dto.getMsgId(), dto);

            return true;
        } catch (com.xzll.business.exception.MsgNotInsertedException e) {
            // ch08批B1(R02)：可重试异常向上传播（消费包装器转 RECONSUME_LATER），不被吞掉（对齐 offline 路径）
            throw e;
        } catch (Exception e) {
            log.error("更新C2C消息接收状态失败: chatId={}, msgId={}", dto.getChatId(), dto.getMsgId(), e);
            return false;
        }
    }

    /**
     * v22：批量更新送达状态——1 次存在性查询 + 1 次 bulkWrite（UNORDERED）替代 N 次 updateFirst。
     * 语义对齐单条版 updateC2CMsgReceivedStatus：终态守卫（已读/已撤回不覆盖）保留；
     * 守卫拦截（文档存在但 0 命中）按成功处理不重试；未落库的返回给调用方做延迟修复/孤儿丢弃。
     * ES 数据同步保持逐条异步（与原语义一致，im-data-sync 消费侧按条索引）。
     */
    @Override
    public java.util.List<C2CReceivedMsgAckAO> batchUpdateC2CMsgReceivedStatus(java.util.List<C2CReceivedMsgAckAO> dtos) {
        java.util.List<C2CReceivedMsgAckAO> notInserted = new java.util.ArrayList<>();
        if (dtos == null || dtos.isEmpty()) {
            return notInserted;
        }
        java.util.List<C2CReceivedMsgAckAO> valid = new java.util.ArrayList<>(dtos.size());
        java.util.List<String> ids = new java.util.ArrayList<>(dtos.size());
        for (C2CReceivedMsgAckAO dto : dtos) {
            if (dto == null || StringUtils.isBlank(dto.getChatId()) || StringUtils.isBlank(dto.getMsgId())) {
                continue;
            }
            valid.add(dto);
            ids.add(dto.getChatId() + "_" + dto.getMsgId());
        }
        if (valid.isEmpty()) {
            return notInserted;
        }
        try {
            // 1. 一次查询定位已落库文档（0 命中的绝不能进 bulk——无法与守卫拦截区分）
            long __segQ = com.xzll.business.metrics.C2CConsumeMetrics.segStart();
            java.util.Set<String> existing = new java.util.HashSet<>(Math.max(16, ids.size()));
            Query existQuery = new Query(Criteria.where("_id").in(ids));
            existQuery.fields().include("_id");
            for (ImC2CMsgRecordMongo doc : mongoTemplate.find(existQuery, ImC2CMsgRecordMongo.class)) {
                existing.add(doc.getId());
            }
            com.xzll.business.metrics.C2CConsumeMetrics.segEnd("ackQuery", __segQ);

            // 2. 已落库的组批量更新（一次网络往返）
            java.util.List<org.springframework.data.util.Pair<Query, org.springframework.data.mongodb.core.query.UpdateDefinition>> ops =
                    new java.util.ArrayList<>(existing.size());
            java.util.Date now = new java.util.Date();
            for (C2CReceivedMsgAckAO dto : valid) {
                String documentId = dto.getChatId() + "_" + dto.getMsgId();
                if (!existing.contains(documentId)) {
                    notInserted.add(dto);
                    continue;
                }
                Query query = new Query(Criteria.where("_id").is(documentId)
                        .and("msgStatus").lt(MsgStatusEnum.MsgStatus.READED.getCode())
                        .and("withdrawFlag").ne(MsgStatusEnum.MsgWithdrawStatus.YES.getCode()));
                Update update = new Update()
                        .set("msgStatus", dto.getMsgStatus())
                        .set("updateTime", now);
                ops.add(org.springframework.data.util.Pair.of(query, update));
            }
            if (!ops.isEmpty()) {
                org.springframework.data.mongodb.core.BulkOperations bulk =
                        mongoTemplate.bulkOps(org.springframework.data.mongodb.core.BulkOperations.BulkMode.UNORDERED,
                                ImC2CMsgRecordMongo.class);
                bulk.updateOne(ops);
                long __segW = com.xzll.business.metrics.C2CConsumeMetrics.segStart();
                com.mongodb.bulk.BulkWriteResult result = bulk.execute();
                com.xzll.business.metrics.C2CConsumeMetrics.segEnd("ackWrite", __segW);
                if (result.getMatchedCount() < ops.size()) {
                    log.debug("批量送达状态更新：{}/{} 命中（其余为终态守卫拦截，单调语义按成功）",
                            result.getMatchedCount(), ops.size());
                }
            }

            // 3. ES 数据同步逐条异步（与原语义一致）
            for (C2CReceivedMsgAckAO dto : valid) {
                if (existing.contains(dto.getChatId() + "_" + dto.getMsgId())) {
                    sendDataSyncMessage(OPERATION_TYPE_UPDATE_STATUS, dto.getChatId(), dto.getMsgId(), dto);
                }
            }
            return notInserted;
        } catch (Exception e) {
            // 批量本身失败（Mongo 不可用等）：整事件重投（调用方抛 MsgPersistFailedException 转 RECONSUME_LATER）
            log.error("批量更新送达状态失败: n={}", valid.size(), e);
            throw new RuntimeException("批量更新送达状态失败: " + e.getMessage(), e);
        }
    }

    /**
     * 更新消息撤回状态
     * 
     * 分片说明：chatId是分片键，更新操作会路由到正确的分片
     */
    @Override
    public boolean updateC2CMsgWithdrawStatus(C2CWithdrawMsgAO dto) {
        if (StringUtils.isBlank(dto.getChatId())) {
            log.error("更新撤回状态失败：分片键chatId不能为空, msgId={}", dto.getMsgId());
            return false;
        }
        log.debug("更新C2C消息撤回状态: chatId={}, msgId={}", dto.getChatId(), dto.getMsgId());
        
        try {
            String documentId = dto.getChatId() + "_" + dto.getMsgId();
            
            Integer withdrawFlag = dto.getWithdrawFlag() != null ? 
                    dto.getWithdrawFlag() : MsgStatusEnum.MsgWithdrawStatus.YES.getCode();
            
            Query query = new Query(Criteria.where("_id").is(documentId));
            // feat-withdraw-offline-push：socket 撤回补 msgStatus=5，对齐 REST MessageWithdrawService
            // ch08批B1(R03)：魔法数 5 收敛为枚举 WITHDRAWN（线上存量文档即此值，仅消魔法数不改数据）
            Update update = new Update()
                    .set("msgStatus", MsgStatusEnum.MsgStatus.WITHDRAWN.getCode())
                    .set("withdrawFlag", withdrawFlag)
                    .set("updateTime", new Date());

            // SEC-18 纵深(3c)：先取消息做归属+时间窗校验（对齐 HTTP 链 MessageWithdrawService），
            // 校验在消息确认存在后执行（无竞态绕过）；拒绝为不可重试终态（WithdrawRejectedException），
            // 由 handler 转正常 ack，防止毒消息循环。
            ImC2CMsgRecordMongo msgRecord = mongoTemplate.findOne(query, ImC2CMsgRecordMongo.class);
            // 并发消费守卫：更新事件可能先于插入事件被消费。0 命中时进程内自旋等待插入落地；
            // 自旋耗尽仍缺失则抛 MsgNotInsertedException（消费包装器转 RECONSUME_LATER 兜底）。
            if (msgRecord == null) {
                for (int i = 0; i < 10; i++) {
                    Thread.sleep(50);
                    msgRecord = mongoTemplate.findOne(query, ImC2CMsgRecordMongo.class);
                    if (msgRecord != null) {
                        break;
                    }
                }
                if (msgRecord == null) {
                    throw new com.xzll.business.exception.MsgNotInsertedException(
                            "消息尚未落库，状态更新待重试: chatId=" + dto.getChatId() + ", msgId=" + dto.getMsgId());
                }
            }
            validateConsumerWithdraw(msgRecord, dto);

            com.mongodb.client.result.UpdateResult result = mongoTemplate.updateFirst(query, update, ImC2CMsgRecordMongo.class);
            if (result.getMatchedCount() == 0) {
                throw new com.xzll.business.exception.MsgNotInsertedException(
                        "撤回状态更新未命中: chatId=" + dto.getChatId() + ", msgId=" + dto.getMsgId());
            }
            
            log.debug("C2C消息撤回状态更新成功: chatId={}, msgId={}, withdrawFlag={}", 
                    dto.getChatId(), dto.getMsgId(), withdrawFlag);
            
            // 发送数据同步消息
            sendDataSyncMessage(OPERATION_TYPE_UPDATE_WITHDRAW, dto.getChatId(), dto.getMsgId(), dto);

            return true;
        } catch (com.xzll.business.exception.MsgNotInsertedException e) {
            // ch08批B1(R02)：可重试异常向上传播（消费包装器转 RECONSUME_LATER），不被吞掉（对齐 offline 路径）
            throw e;
        } catch (com.xzll.business.exception.WithdrawRejectedException e) {
            // SEC-18 纵深(3c)：终态拒绝原样上抛（handler 转正常 ack）
            throw e;
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            log.error("更新C2C消息撤回状态被中断: chatId={}, msgId={}", dto.getChatId(), dto.getMsgId());
            return false;
        } catch (Exception e) {
            log.error("更新C2C消息撤回状态失败: chatId={}, msgId={}", dto.getChatId(), dto.getMsgId(), e);
            return false;
        }
    }

    /** SEC-18 纵深(3c)：撤回时间窗（与 HTTP 链 MessageWithdrawService 一致：2 分钟） */
    private static final long CONSUMER_WITHDRAW_TIME_LIMIT_MS = 2 * 60 * 1000L;

    /**
     * SEC-18 纵深(3c)：消费端撤回二次校验（归属+时间窗）。
     * 必须在消息确认存在后调用（无竞态绕过窗口）。失败抛 WithdrawRejectedException（终态拒绝）。
     */
    private void validateConsumerWithdraw(ImC2CMsgRecordMongo msgRecord, C2CWithdrawMsgAO dto) {
        // 归属：操作者 ∈ {消息 from, to}
        String operator = dto.getFromUserId();
        boolean participant = operator != null
                && (operator.equals(msgRecord.getFromUserId()) || operator.equals(msgRecord.getToUserId()));
        if (!participant) {
            log.warn("【SEC-18 纵深】撤回操作者非会话参与方被拒 - operator:{}, msgFrom:{}, msgTo:{}, msgId:{}",
                    operator, msgRecord.getFromUserId(), msgRecord.getToUserId(), dto.getMsgId());
            throw new com.xzll.business.exception.WithdrawRejectedException("操作者非会话参与方，拒绝撤回");
        }
        // 时间窗：msgCreateTime 距 now ≤2 分钟
        Long msgCreateTime = msgRecord.getMsgCreateTime();
        if (msgCreateTime != null && msgCreateTime > 0) {
            long elapsed = System.currentTimeMillis() - msgCreateTime;
            if (elapsed > CONSUMER_WITHDRAW_TIME_LIMIT_MS) {
                log.warn("【SEC-18 纵深】撤回超过2分钟时间窗被拒 - msgId:{}, elapsed:{}ms",
                        dto.getMsgId(), elapsed);
                throw new com.xzll.business.exception.WithdrawRejectedException("超过2分钟撤回时间窗，拒绝撤回");
            }
        }
    }

    /**
     * 水位线批量更新已读状态：将 chatId 下 msgId <= lastReadMsgId 的所有未读消息标记为已读
     * 分片说明：chatId是分片键，批量更新会路由到正确的分片
     */
    @Override
    public long batchUpdateReadStatus(String chatId, String lastReadMsgId) {
        if (StringUtils.isBlank(chatId)) {
            log.error("批量更新已读状态失败：分片键chatId不能为空, lastReadMsgId={}", lastReadMsgId);
            return 0;
        }
        if (StringUtils.isBlank(lastReadMsgId)) {
            log.warn("批量更新已读状态失败：lastReadMsgId为空, chatId={}", chatId);
            return 0;
        }
        try {
            // fix-c2c-read-flaky：msgId 在 Mongo 中存储为 String（雪花ID字符串），
            // 修复前 lte(Long) 触发 BSON 类型序比较（Number < String），String<=Long 恒 false →
            // 水位线批量已读永远更新 0 行 → 重进会话历史拉取恒为未读。
            // 现用 $expr + $convert 把字段侧转成 long 做数值比较；onError/onNull 用 Long.MAX_VALUE：
            // BSON 类型序 Null 排在 Numbers 之前，若返回 null，null <= 水位线 求值为 true，
            // 会把非数值/缺失 msgId 的脏数据误标已读 → 不可转换/缺失一律置 MAX_VALUE（>任何真实雪花ID）→ lte false 排除。
            Document expr = new Document("$lte", List.of(
                    new Document("$convert",
                            new Document("input", "$msgId")
                                    .append("to", "long")
                                    .append("onError", Long.MAX_VALUE)
                                    .append("onNull", Long.MAX_VALUE)),
                    Long.parseLong(lastReadMsgId)));
            Query query = new BasicQuery(
                    new Document("chatId", chatId)
                            .append("msgStatus",
                                    new Document("$lt", MsgStatusEnum.MsgStatus.READED.getCode()))
                            .append("$expr", expr));
            Update update = new Update()
                .set("msgStatus", MsgStatusEnum.MsgStatus.READED.getCode())
                .set("updateTime", new Date());

            var result = mongoTemplate.updateMulti(query, update, ImC2CMsgRecordMongo.class);
            log.debug("批量更新已读状态: chatId={}, lastReadMsgId={}, 更新条数={}", chatId, lastReadMsgId, result.getModifiedCount());
            return result.getModifiedCount();
        } catch (Exception e) {
            log.error("批量更新已读状态失败: chatId={}, lastReadMsgId={}", chatId, lastReadMsgId, e);
            return 0;
        }
    }

    /**
     * 根据消息ID查询消息记录（分片优化查询）
     * 
     * 分片说明：查询时必须带上chatId（分片键），确保路由到正确分片
     */
    @Override
    public ImC2CMsgRecord getMessageByMsgId(String chatId, String msgId) {
        // chatId是分片键，必须非空才能精确路由到对应分片
        if (StringUtils.isBlank(chatId)) {
            log.error("查询消息失败：分片键chatId不能为空, msgId={}", msgId);
            return null;
        }
        if (StringUtils.isBlank(msgId)) {
            log.warn("msgId为空，无法查询消息记录");
            return null;
        }
        
        log.debug("根据消息ID查询消息记录: chatId={}, msgId={}", chatId, msgId);
        
        try {
            String documentId = chatId + "_" + msgId;
            Optional<ImC2CMsgRecordMongo> mongoRecord = mongoRepository.findById(documentId);
            
            if (mongoRecord.isPresent()) {
                ImC2CMsgRecord record = mongoRecord.get().toRecord();
                log.debug("成功查询到消息记录: chatId={}, msgId={}", chatId, msgId);
                return record;
            } else {
                log.warn("未找到消息记录: chatId={}, msgId={}", chatId, msgId);
                return null;
            }
        } catch (Exception e) {
            log.error("根据消息ID查询消息记录失败: chatId={}, msgId={}", chatId, msgId, e);
            return null;
        }
    }

    /**
     * 批量查询最后一条消息记录
     */
    @Override
    public Map<String, ImC2CMsgRecord> batchGetLastMessages(Map<String, String> chatMsgIds) {
        log.debug("批量查询最后一条消息记录: chatMsgIds={}", chatMsgIds);
        Map<String, ImC2CMsgRecord> lastMsgMap = new HashMap<>();
        
        if (chatMsgIds == null || chatMsgIds.isEmpty()) {
            return lastMsgMap;
        }
        
        try {
            // 构建文档ID列表
            List<String> documentIds = chatMsgIds.entrySet().stream()
                    .filter(e -> StringUtils.isNotBlank(e.getKey()) && StringUtils.isNotBlank(e.getValue()))
                    .map(e -> e.getKey() + "_" + e.getValue())
                    .collect(Collectors.toList());
            
            // 批量查询
            List<ImC2CMsgRecordMongo> mongoRecords = (List<ImC2CMsgRecordMongo>) mongoRepository.findAllById(documentIds);
            
            // 转换结果
            for (ImC2CMsgRecordMongo mongoRecord : mongoRecords) {
                ImC2CMsgRecord record = mongoRecord.toRecord();
                lastMsgMap.put(record.getChatId(), record);
            }
            
            log.debug("批量查询最后一条消息记录完成，查询到{}条记录", lastMsgMap.size());
        } catch (Exception e) {
            log.error("批量查询最后一条消息失败", e);
        }
        
        return lastMsgMap;
    }

    /**
     * 批量查询每个会话的最后一条消息记录
     */
    @Override
    public Map<String, ImC2CMsgRecord> batchGetLastMessagesByChatIds(List<String> chatIds) {
        log.debug("批量查询每个会话的最后一条消息记录: chatIds={}", chatIds);
        Map<String, ImC2CMsgRecord> lastMsgMap = new HashMap<>();
        
        if (chatIds == null || chatIds.isEmpty()) {
            return lastMsgMap;
        }
        
        try {
            // 对每个会话查询最后一条消息
            for (String chatId : chatIds) {
                if (StringUtils.isNotBlank(chatId)) {
                    Optional<ImC2CMsgRecordMongo> lastMsg = mongoRepository
                            .findFirstByChatIdOrderByMsgCreateTimeDesc(chatId);
                    lastMsg.ifPresent(msg -> lastMsgMap.put(chatId, msg.toRecord()));
                }
            }
            
            log.debug("批量查询最后一条消息记录完成，查询到{}条记录", lastMsgMap.size());
        } catch (Exception e) {
            log.error("批量查询每个会话的最后一条消息失败", e);
        }
        
        return lastMsgMap;
    }

    /**
     * 批量查询消息记录（根据文档ID列表）
     */
    @Override
    public Map<String, ImC2CMsgRecord> batchGetMessages(List<String> rowKeys) {
        log.debug("批量查询消息记录: rowKeys数量={}", rowKeys != null ? rowKeys.size() : 0);
        Map<String, ImC2CMsgRecord> result = new HashMap<>();
        
        if (rowKeys == null || rowKeys.isEmpty()) {
            return result;
        }
        
        try {
            // rowKeys 格式为 chatId_msgId，与 MongoDB 的 _id 格式一致
            List<ImC2CMsgRecordMongo> mongoRecords = (List<ImC2CMsgRecordMongo>) mongoRepository.findAllById(rowKeys);
            
            for (ImC2CMsgRecordMongo mongoRecord : mongoRecords) {
                result.put(mongoRecord.getId(), mongoRecord.toRecord());
            }
            
            log.debug("批量查询消息完成，请求{}条，返回{}条", rowKeys.size(), result.size());
        } catch (Exception e) {
            log.error("批量查询消息失败, rowKeys数量={}", rowKeys.size(), e);
        }
        
        return result;
    }

    /**
     * 查询聊天历史记录
     * 
     * 支持功能：
     * - 按会话ID查询
     * - 支持正序/倒序
     * - 支持分页（游标分页）
     * - 支持时间范围过滤
     */
    @Override
    public ChatHistoryResponseDTO queryChatHistory(ChatHistoryQueryDTO queryDTO) {
        log.debug("开始查询聊天历史记录: chatId={}, userId={}, lastMsgId={}, pageSize={}, startTime={}, endTime={}", 
                queryDTO.getChatId(), queryDTO.getUserId(), queryDTO.getLastMsgId(), 
                queryDTO.getPageSize(), queryDTO.getStartTime(), queryDTO.getEndTime());

        ChatHistoryResponseDTO response = new ChatHistoryResponseDTO();
        response.setMessages(new ArrayList<>());
        response.setHasMore(false);
        response.setCurrentPageSize(0);
        response.setTotalCount(0);

        if (StringUtils.isBlank(queryDTO.getChatId())) {
            log.warn("chatId为空，无法查询聊天历史");
            return response;
        }

        try {
            // 构建查询条件
            Criteria criteria = Criteria.where("chatId").is(queryDTO.getChatId());
            
            // 添加时间范围条件
            if (queryDTO.getStartTime() != null && queryDTO.getEndTime() != null) {
                criteria.and("msgCreateTime").gte(queryDTO.getStartTime()).lte(queryDTO.getEndTime());
            } else if (queryDTO.getStartTime() != null) {
                criteria.and("msgCreateTime").gte(queryDTO.getStartTime());
            } else if (queryDTO.getEndTime() != null) {
                criteria.and("msgCreateTime").lte(queryDTO.getEndTime());
            }
            
            // 游标分页：使用 msgCreateTime + msgId 复合游标。
            // 只按时间过滤会在同一毫秒/同一时间戳存在多条消息时跳过数据。
            if (StringUtils.isNotBlank(queryDTO.getLastMsgId())) {
                String lastDocId = queryDTO.getChatId() + "_" + queryDTO.getLastMsgId();
                Optional<ImC2CMsgRecordMongo> lastMsg = mongoRepository.findById(lastDocId);
                if (lastMsg.isPresent()) {
                    Long lastMsgTime = lastMsg.get().getMsgCreateTime();
                    String lastMessageId = lastMsg.get().getMsgId();
                    if (queryDTO.getReverse()) {
                        // 倒序查询：获取比游标更早的消息
                        criteria.orOperator(
                                Criteria.where("msgCreateTime").lt(lastMsgTime),
                                Criteria.where("msgCreateTime").is(lastMsgTime).and("msgId").lt(lastMessageId)
                        );
                    } else {
                        // 正序查询：获取比游标更新的消息
                        criteria.orOperator(
                                Criteria.where("msgCreateTime").gt(lastMsgTime),
                                Criteria.where("msgCreateTime").is(lastMsgTime).and("msgId").gt(lastMessageId)
                        );
                    }
                }
            }
            
            // 构建排序
            Sort sort = queryDTO.getReverse() ? 
                    Sort.by(Sort.Order.desc("msgCreateTime"), Sort.Order.desc("msgId")) :
                    Sort.by(Sort.Order.asc("msgCreateTime"), Sort.Order.asc("msgId"));
            
            // 多查询一条用于判断是否还有更多数据
            Pageable pageable = PageRequest.of(0, queryDTO.getPageSize() + 1, sort);
            
            // 执行查询
            Query query = new Query(criteria).with(pageable);
            List<ImC2CMsgRecordMongo> mongoRecords = mongoTemplate.find(query, ImC2CMsgRecordMongo.class);
            
            // 转换结果
            List<ChatHistoryResponseDTO.ChatMessageVO> messages = new ArrayList<>();
            int count = 0;
            for (ImC2CMsgRecordMongo mongoRecord : mongoRecords) {
                if (count >= queryDTO.getPageSize()) {
                    response.setHasMore(true);
                    break;
                }
                messages.add(convertToMessageVO(mongoRecord));
                count++;
            }
            
            // 设置响应数据
            response.setMessages(messages);
            response.setCurrentPageSize(messages.size());
            response.setTotalCount(messages.size());

            // 设置下一页的lastMsgId
            if (!messages.isEmpty() && response.getHasMore()) {
                ChatHistoryResponseDTO.ChatMessageVO lastMsg = messages.get(messages.size() - 1);
                response.setNextLastMsgId(lastMsg.getMsgId());
            }

            // 引用/收藏跳转（jumpToMessage）单聊同构：分页游标严格排除锚点本身，客户端
            // 可能没有锚点副本（助手引用只有 msgId），includeAnchor=true 时把锚点补进本页
            // 且不占分页额度；锚点同样受查询时间窗约束（清空水位已在 controller 折算进
            // startTime），水位前的历史不得借跳转绕过。必须在 nextLastMsgId 之后并入，
            // 且插入位置与排序方向一致，避免污染分页游标。
            if (Boolean.TRUE.equals(queryDTO.getIncludeAnchor()) && StringUtils.isNotBlank(queryDTO.getLastMsgId())) {
                Optional<ImC2CMsgRecordMongo> anchor =
                        mongoRepository.findById(queryDTO.getChatId() + "_" + queryDTO.getLastMsgId());
                if (anchor.isPresent()) {
                    ImC2CMsgRecordMongo anchorMsg = anchor.get();
                    Long anchorTime = anchorMsg.getMsgCreateTime();
                    boolean inWindow = anchorTime != null
                            && (queryDTO.getStartTime() == null || anchorTime >= queryDTO.getStartTime())
                            && (queryDTO.getEndTime() == null || anchorTime <= queryDTO.getEndTime());
                    if (inWindow) {
                        ChatHistoryResponseDTO.ChatMessageVO anchorVO = convertToMessageVO(anchorMsg);
                        if (Boolean.TRUE.equals(queryDTO.getReverse())) {
                            messages.add(0, anchorVO);
                        } else {
                            messages.add(anchorVO);
                        }
                        response.setCurrentPageSize(messages.size());
                        response.setTotalCount(messages.size());
                        log.info("C2C历史锚点已并入本页: chatId={}, msgId={}, anchorTime={}",
                                queryDTO.getChatId(), queryDTO.getLastMsgId(), anchorTime);
                    }
                }
            }

            log.debug("聊天历史查询完成: chatId={}, 查询到{}条记录, hasMore={}", 
                    queryDTO.getChatId(), messages.size(), response.getHasMore());
            
        } catch (Exception e) {
            log.error("查询聊天历史记录失败: chatId={}, userId={}", 
                    queryDTO.getChatId(), queryDTO.getUserId(), e);
        }
        
        return response;
    }

    // ==================== 私有辅助方法 ====================

    /**
     * 校验消息内容格式
     *
     * 规则：
     * - TEXT_MSG(1) / SYSTEM_MSG(9): content 为普通字符串，不要求 JSON
     * - 其他类型: content 必须是合法的 JSON 对象，且包含必要的字段
     */
    private void validateMsgContent(C2CSendMsgAO dto) {
        int format = dto.getMsgFormat() != null ? dto.getMsgFormat() : 1;
        String content = dto.getMsgContent();

        // 文本消息 / 系统消息：不校验 JSON
        if (format == MsgFormatEnum.TEXT_MSG.getCode() || format == MsgFormatEnum.SYSTEM_MSG.getCode()) {
            return;
        }

        // 其他消息类型：content 必须是合法 JSON
        if (StringUtils.isBlank(content)) {
            log.warn("非文本消息(format={})内容为空，msgId={}", format, dto.getMsgId());
            return;
        }

        try {
            cn.hutool.json.JSONObject json = cn.hutool.json.JSONUtil.parseObj(content);

            switch (format) {
                case 2: // VOICE_MSG：校验 url 字段
                    if (!json.containsKey("url")) {
                        log.warn("语音消息缺少 url 字段，msgId={}, content={}", dto.getMsgId(), content);
                    }
                    break;
                case 3: // LOCATION_MSG：校验 lat/lng 字段
                    if (!json.containsKey("lat") || !json.containsKey("lng")) {
                        log.warn("地理位置消息缺少 lat/lng 字段，msgId={}, content={}", dto.getMsgId(), content);
                    }
                    break;
                case 4: // IMAGE_MSG：校验 url 字段
                    if (!json.containsKey("url")) {
                        log.warn("图片消息缺少 url 字段，msgId={}, content={}", dto.getMsgId(), content);
                    }
                    break;
                case 5: // VIDEO_MSG：校验 url 字段
                    if (!json.containsKey("url")) {
                        log.warn("视频消息缺少 url 字段，msgId={}, content={}", dto.getMsgId(), content);
                    }
                    break;
                case 6: // FILE_MSG：校验 url/name 字段
                    if (!json.containsKey("url") || !json.containsKey("name")) {
                        log.warn("文件消息缺少 url/name 字段，msgId={}, content={}", dto.getMsgId(), content);
                    }
                    break;
                default:
                    break;
            }
        } catch (Exception e) {
            log.warn("非文本消息(format={})内容非合法JSON，msgId={}, content={}", format, dto.getMsgId(), content);
        }
    }

    /**
     * 将 C2CSendMsgAO 转换为 MongoDB 实体
     */
    private ImC2CMsgRecordMongo convertToMongoEntity(C2CSendMsgAO dto) {
        ImC2CMsgRecordMongo entity = new ImC2CMsgRecordMongo();
        entity.setChatId(dto.getChatId());
        entity.setMsgId(dto.getMsgId());
        entity.setClientMsgId(dto.getClientMsgId()); // ch08批C：幂等键落库
        entity.setFromUserId(dto.getFromUserId());
        entity.setToUserId(dto.getToUserId());
        entity.setMsgFormat(dto.getMsgFormat());
        entity.setMsgContent(dto.getMsgContent());
        entity.setMsgCreateTime(dto.getMsgCreateTime());
        entity.setMsgStatus(MsgStatusEnum.MsgStatus.SERVER_RECEIVED.getCode());
        entity.setRetryCount(0);
        entity.setWithdrawFlag(MsgStatusEnum.MsgWithdrawStatus.NO.getCode());
        entity.setCreateTime(new Date());
        entity.setUpdateTime(new Date());

        // 引用回复字段透传落库（fix-chat-write-feedback §3）
        if (StringUtils.isNotBlank(dto.getReplyToMsgId())) {
            entity.setReplyToMsgId(dto.getReplyToMsgId());
            entity.setReplyToContent(dto.getReplyToContent());
            entity.setReplyToUserId(dto.getReplyToUserId());
            entity.setReplyToNickname(dto.getReplyToNickname());
        }

        // 构建文档ID
        entity.buildId();

        return entity;
    }

    /**
     * 将 MongoDB 实体转换为 ChatMessageVO
     */
    private ChatHistoryResponseDTO.ChatMessageVO convertToMessageVO(ImC2CMsgRecordMongo mongoRecord) {
        ChatHistoryResponseDTO.ChatMessageVO vo = new ChatHistoryResponseDTO.ChatMessageVO();
        vo.setRowkey(mongoRecord.getId());
        vo.setChatId(mongoRecord.getChatId());
        vo.setMsgId(mongoRecord.getMsgId());
        vo.setFromUserId(mongoRecord.getFromUserId());
        vo.setToUserId(mongoRecord.getToUserId());
        vo.setMsgFormat(mongoRecord.getMsgFormat());
        vo.setMsgContent(mongoRecord.getMsgContent());
        vo.setMsgCreateTime(mongoRecord.getMsgCreateTime());
        vo.setMsgStatus(mongoRecord.getMsgStatus());
        vo.setWithdrawFlag(mongoRecord.getWithdrawFlag());

        // 引用回复信息回填（fix-chat-write-feedback §3）
        // JSON key 对齐 SDK _parseReplyInfoFromJson：replyMsgId/replyContent/replyFrom/replyFromNickname
        if (StringUtils.isNotBlank(mongoRecord.getReplyToMsgId())) {
            ChatHistoryResponseDTO.ReplyInfoVO replyInfoVO = new ChatHistoryResponseDTO.ReplyInfoVO();
            replyInfoVO.setReplyMsgId(mongoRecord.getReplyToMsgId());
            replyInfoVO.setReplyContent(mongoRecord.getReplyToContent());
            replyInfoVO.setReplyFrom(mongoRecord.getReplyToUserId());
            replyInfoVO.setReplyFromNickname(mongoRecord.getReplyToNickname());
            vo.setReplyInfo(replyInfoVO);
        }

        if (mongoRecord.getCreateTime() != null) {
            vo.setCreateTime(mongoRecord.getCreateTime().getTime());
        }
        if (mongoRecord.getUpdateTime() != null) {
            vo.setUpdateTime(mongoRecord.getUpdateTime().getTime());
        }
        
        return vo;
    }

    /**
     * 发送消息到RocketMQ进行数据同步
     */
    private void sendToRocketMQ(C2CSendMsgAO dto) {
        sendDataSyncMessage(dto, OPERATION_TYPE_SAVE);
    }

    /**
     * 发送数据同步消息到RocketMQ
     */
    private void sendDataSyncMessage(C2CSendMsgAO dto, String operationType) {
        try {
            if (!dataSyncEnabled) {
                return;
            }
            log.debug("开始发送数据同步消息，operationType: {}, chatId: {}, msgId: {}",
                    operationType, dto.getChatId(), dto.getMsgId());
            
            // 构造数据同步消息格式
            Map<String, Object> dataSyncMessage = new HashMap<>();
            dataSyncMessage.put("operationType", operationType);
            dataSyncMessage.put("dataType", DATA_TYPE_C2C_MSG_RECORD);
            dataSyncMessage.put("data", dto);

            String jsonStr = JSONUtil.toJsonStr(dataSyncMessage);
            ClusterEvent event = new ClusterEvent();
            event.setClusterEventType(ImConstant.ClusterEventTypeConstant.C2C_DATA_SYNC);
            event.setData(jsonStr);

            rocketMqProducerWrap.sendClusterEventAsync(XZLL_DATA_SYNC_TOPIC, event, dto.getChatId());
            
            log.debug("数据同步消息发送成功，topic: {}, operationType: {}, chatId: {}, msgId: {}", 
                    XZLL_DATA_SYNC_TOPIC, operationType, dto.getChatId(), dto.getMsgId());
        } catch (Exception e) {
            log.error("数据同步消息发送失败，operationType: {}, chatId: {}, msgId: {}",
                    operationType, dto.getChatId(), dto.getMsgId(), e);
        }
    }

    /**
     * 发送通用数据同步消息到RocketMQ
     */
    private void sendDataSyncMessage(String operationType, String chatId, String msgId, Object data) {
        try {
            if (!dataSyncEnabled) {
                return;
            }
            log.debug("开始发送数据同步消息，operationType: {}, chatId: {}, msgId: {}",
                    operationType, chatId, msgId);

            // 构造数据同步消息格式
            Map<String, Object> dataSyncMessage = new HashMap<>();
            dataSyncMessage.put("operationType", operationType);
            dataSyncMessage.put("dataType", DATA_TYPE_C2C_MSG_RECORD);

            // 更新操作时，只发送必要字段
            // 因为 ACK 消息中的 from/to 是调换的，会覆盖 ES 中正确的字段
            if (OPERATION_TYPE_UPDATE_STATUS.equals(operationType) ||
                OPERATION_TYPE_UPDATE_WITHDRAW.equals(operationType)) {
                Map<String, Object> updateData = new HashMap<>();
                updateData.put("chatId", chatId);
                updateData.put("msgId", msgId);
                updateData.put("msgStatus", getMsgStatus(data));
                updateData.put("withdrawFlag", getWithdrawFlag(data));
                dataSyncMessage.put("data", updateData);

                log.debug("【DEBUG-更新操作】只发送必要字段 - chatId={}, msgId={}, 不发送 fromUserId/toUserId",
                    chatId, msgId);
            } else {
                // 新增操作时，发送完整数据
                dataSyncMessage.put("data", data);
            }

            ClusterEvent event = new ClusterEvent();
            event.setClusterEventType(ImConstant.ClusterEventTypeConstant.C2C_DATA_SYNC);
            event.setData(JSONUtil.toJsonStr(dataSyncMessage));

            rocketMqProducerWrap.sendClusterEventAsync(XZLL_DATA_SYNC_TOPIC, event, chatId);

            log.debug("数据同步消息发送成功，topic: {}, operationType: {}, chatId: {}, msgId: {}",
                    XZLL_DATA_SYNC_TOPIC, operationType, chatId, msgId);
        } catch (Exception e) {
            log.error("数据同步消息发送失败，operationType: {}, chatId: {}, msgId: {}",
                    operationType, chatId, msgId, e);
        }
    }

    /**
     * 从 data 对象中提取 msgStatus
     */
    private Integer getMsgStatus(Object data) {
        if (data instanceof C2COffLineMsgAO) {
            return ((C2COffLineMsgAO) data).getMsgStatus();
        } else if (data instanceof C2CReceivedMsgAckAO) {
            return ((C2CReceivedMsgAckAO) data).getMsgStatus();
        }
        // C2CWithdrawMsgAO 没有 msgStatus 字段，返回 null
        return null;
    }

    /**
     * 从 data 对象中提取 withdrawFlag
     */
    private Integer getWithdrawFlag(Object data) {
        if (data instanceof C2CWithdrawMsgAO) {
            return ((C2CWithdrawMsgAO) data).getWithdrawFlag();
        }
        return null;
    }

    // ==================== 新增：分页查询方法（支持ES实体格式） ====================

    /**
     * 根据会话ID查询消息（分页）
     */
    @Override
    public org.springframework.data.domain.Page<ImC2CMsgRecordES> queryByChatId(
            String chatId, org.springframework.data.domain.Pageable pageable) {
        log.debug("MongoDB分页查询 - chatId: {}, page: {}, size: {}",
            chatId, pageable.getPageNumber(), pageable.getPageSize());

        try {
            Query query = new Query(Criteria.where("chatId").is(chatId));
            query.with(org.springframework.data.domain.Sort.by(
                org.springframework.data.domain.Sort.Direction.DESC, "msgCreateTime"));

            // 添加分页
            query.skip((long) pageable.getPageSize() * pageable.getPageNumber());
            query.limit(pageable.getPageSize());

            List<ImC2CMsgRecordMongo> mongoRecords = mongoTemplate.find(query, ImC2CMsgRecordMongo.class);
            long total = mongoTemplate.count(query.skip(-1).limit(-1), ImC2CMsgRecordMongo.class);

            // 转换为ES实体
            List<ImC2CMsgRecordES> esRecords = mongoRecords.stream()
                .map(this::convertMongoToES)
                .collect(java.util.stream.Collectors.toList());

            log.debug("MongoDB分页查询完成 - chatId: {}, 结果数: {}, 总数: {}",
                chatId, esRecords.size(), total);

            return new org.springframework.data.domain.PageImpl<>(esRecords, pageable, total);

        } catch (Exception e) {
            log.error("MongoDB分页查询失败 - chatId: {}", chatId, e);
            return org.springframework.data.domain.Page.empty();
        }
    }

    /**
     * 根据发送者ID查询消息（分页）
     */
    @Override
    public org.springframework.data.domain.Page<ImC2CMsgRecordES> queryByFromUserId(
            String fromUserId, org.springframework.data.domain.Pageable pageable) {
        log.debug("MongoDB分页查询 - fromUserId: {}, page: {}, size: {}",
            fromUserId, pageable.getPageNumber(), pageable.getPageSize());

        try {
            Query query = new Query(Criteria.where("fromUserId").is(fromUserId));
            query.with(org.springframework.data.domain.Sort.by(
                org.springframework.data.domain.Sort.Direction.DESC, "msgCreateTime"));

            query.skip((long) pageable.getPageSize() * pageable.getPageNumber());
            query.limit(pageable.getPageSize());

            List<ImC2CMsgRecordMongo> mongoRecords = mongoTemplate.find(query, ImC2CMsgRecordMongo.class);
            long total = mongoTemplate.count(query.skip(-1).limit(-1), ImC2CMsgRecordMongo.class);

            List<ImC2CMsgRecordES> esRecords = mongoRecords.stream()
                .map(this::convertMongoToES)
                .collect(java.util.stream.Collectors.toList());

            log.debug("MongoDB分页查询完成 - fromUserId: {}, 结果数: {}, 总数: {}",
                fromUserId, esRecords.size(), total);

            return new org.springframework.data.domain.PageImpl<>(esRecords, pageable, total);

        } catch (Exception e) {
            log.error("MongoDB分页查询失败 - fromUserId: {}", fromUserId, e);
            return org.springframework.data.domain.Page.empty();
        }
    }

    /**
     * 根据接收者ID查询消息（分页）
     */
    @Override
    public org.springframework.data.domain.Page<ImC2CMsgRecordES> queryByToUserId(
            String toUserId, org.springframework.data.domain.Pageable pageable) {
        log.debug("MongoDB分页查询 - toUserId: {}, page: {}, size: {}",
            toUserId, pageable.getPageNumber(), pageable.getPageSize());

        try {
            Query query = new Query(Criteria.where("toUserId").is(toUserId));
            query.with(org.springframework.data.domain.Sort.by(
                org.springframework.data.domain.Sort.Direction.DESC, "msgCreateTime"));

            query.skip((long) pageable.getPageSize() * pageable.getPageNumber());
            query.limit(pageable.getPageSize());

            List<ImC2CMsgRecordMongo> mongoRecords = mongoTemplate.find(query, ImC2CMsgRecordMongo.class);
            long total = mongoTemplate.count(query.skip(-1).limit(-1), ImC2CMsgRecordMongo.class);

            List<ImC2CMsgRecordES> esRecords = mongoRecords.stream()
                .map(this::convertMongoToES)
                .collect(java.util.stream.Collectors.toList());

            log.debug("MongoDB分页查询完成 - toUserId: {}, 结果数: {}, 总数: {}",
                toUserId, esRecords.size(), total);

            return new org.springframework.data.domain.PageImpl<>(esRecords, pageable, total);

        } catch (Exception e) {
            log.error("MongoDB分页查询失败 - toUserId: {}", toUserId, e);
            return org.springframework.data.domain.Page.empty();
        }
    }

    /**
     * 根据消息内容查询（分页，模糊搜索）
     */
    @Override
    public org.springframework.data.domain.Page<ImC2CMsgRecordES> queryByContent(
            String content, String participantUserId, org.springframework.data.domain.Pageable pageable) {
        log.debug("MongoDB分页查询（模糊搜索） - content: {}, participantUserId: {}, page: {}, size: {}",
            content, participantUserId, pageable.getPageNumber(), pageable.getPageSize());

        try {
            // 使用正则表达式进行模糊搜索
            Criteria criteria = Criteria.where("msgContent").regex(Pattern.quote(content), "i"); // Pattern.quote防ReDoS
            // SEC-11: 参与者 OR 谓词下推查询条件（fromUserId=me OR toUserId=me），分页不可绕过
            criteria = criteria.orOperator(
                Criteria.where("fromUserId").is(participantUserId),
                Criteria.where("toUserId").is(participantUserId));
            Query query = new Query(criteria);
            query.with(org.springframework.data.domain.Sort.by(
                org.springframework.data.domain.Sort.Direction.DESC, "msgCreateTime"));

            query.skip((long) pageable.getPageSize() * pageable.getPageNumber());
            query.limit(pageable.getPageSize());

            List<ImC2CMsgRecordMongo> mongoRecords = mongoTemplate.find(query, ImC2CMsgRecordMongo.class);
            long total = mongoTemplate.count(query.skip(-1).limit(-1), ImC2CMsgRecordMongo.class);

            List<ImC2CMsgRecordES> esRecords = mongoRecords.stream()
                .map(this::convertMongoToES)
                .collect(java.util.stream.Collectors.toList());

            log.debug("MongoDB分页查询完成 - content: {}, 结果数: {}, 总数: {}",
                content, esRecords.size(), total);

            return new org.springframework.data.domain.PageImpl<>(esRecords, pageable, total);

        } catch (Exception e) {
            log.error("MongoDB分页查询失败 - content: {}", content, e);
            return org.springframework.data.domain.Page.empty();
        }
    }

    /**
     * 根据会话ID和内容查询（分页）
     */
    @Override
    public org.springframework.data.domain.Page<ImC2CMsgRecordES> queryByChatIdAndContent(
            String chatId, String content, org.springframework.data.domain.Pageable pageable) {
        log.debug("MongoDB分页查询 - chatId: {}, content: {}, page: {}, size: {}",
            chatId, content, pageable.getPageNumber(), pageable.getPageSize());

        try {
            Criteria criteria = Criteria.where("chatId").is(chatId)
                .and("msgContent").regex(Pattern.quote(content), "i"); // Pattern.quote防ReDoS
            Query query = new Query(criteria);
            query.with(org.springframework.data.domain.Sort.by(
                org.springframework.data.domain.Sort.Direction.DESC, "msgCreateTime"));

            query.skip((long) pageable.getPageSize() * pageable.getPageNumber());
            query.limit(pageable.getPageSize());

            List<ImC2CMsgRecordMongo> mongoRecords = mongoTemplate.find(query, ImC2CMsgRecordMongo.class);
            long total = mongoTemplate.count(query.skip(-1).limit(-1), ImC2CMsgRecordMongo.class);

            List<ImC2CMsgRecordES> esRecords = mongoRecords.stream()
                .map(this::convertMongoToES)
                .collect(java.util.stream.Collectors.toList());

            log.debug("MongoDB分页查询完成 - chatId: {}, content: {}, 结果数: {}, 总数: {}",
                chatId, content, esRecords.size(), total);

            return new org.springframework.data.domain.PageImpl<>(esRecords, pageable, total);

        } catch (Exception e) {
            log.error("MongoDB分页查询失败 - chatId: {}, content: {}", chatId, content, e);
            return org.springframework.data.domain.Page.empty();
        }
    }

    /**
     * 根据时间范围查询（分页）
     */
    @Override
    public org.springframework.data.domain.Page<ImC2CMsgRecordES> queryByTimeRange(
            String chatId, Long startTime, Long endTime, org.springframework.data.domain.Pageable pageable) {
        log.debug("MongoDB分页查询 - chatId: {}, startTime: {}, endTime: {}, page: {}, size: {}",
            chatId, startTime, endTime, pageable.getPageNumber(), pageable.getPageSize());

        try {
            Criteria criteria = Criteria.where("chatId").is(chatId);
            if (startTime != null && endTime != null) {
                criteria.and("msgCreateTime").gte(startTime).lte(endTime);
            } else if (startTime != null) {
                criteria.and("msgCreateTime").gte(startTime);
            } else if (endTime != null) {
                criteria.and("msgCreateTime").lte(endTime);
            }

            Query query = new Query(criteria);
            query.with(org.springframework.data.domain.Sort.by(
                org.springframework.data.domain.Sort.Direction.DESC, "msgCreateTime"));

            query.skip((long) pageable.getPageSize() * pageable.getPageNumber());
            query.limit(pageable.getPageSize());

            List<ImC2CMsgRecordMongo> mongoRecords = mongoTemplate.find(query, ImC2CMsgRecordMongo.class);
            long total = mongoTemplate.count(query.skip(-1).limit(-1), ImC2CMsgRecordMongo.class);

            List<ImC2CMsgRecordES> esRecords = mongoRecords.stream()
                .map(this::convertMongoToES)
                .collect(java.util.stream.Collectors.toList());

            log.debug("MongoDB分页查询完成 - chatId: {}, 结果数: {}, 总数: {}",
                chatId, esRecords.size(), total);

            return new org.springframework.data.domain.PageImpl<>(esRecords, pageable, total);

        } catch (Exception e) {
            log.error("MongoDB分页查询失败 - chatId: {}, startTime: {}, endTime: {}",
                chatId, startTime, endTime, e);
            return org.springframework.data.domain.Page.empty();
        }
    }

    /**
     * 根据消息状态查询（分页）
     */
    @Override
    public org.springframework.data.domain.Page<ImC2CMsgRecordES> queryByMsgStatus(
            String chatId, Integer msgStatus, org.springframework.data.domain.Pageable pageable) {
        log.debug("MongoDB分页查询 - chatId: {}, msgStatus: {}, page: {}, size: {}",
            chatId, msgStatus, pageable.getPageNumber(), pageable.getPageSize());

        try {
            Criteria criteria = Criteria.where("chatId").is(chatId)
                .and("msgStatus").is(msgStatus);
            Query query = new Query(criteria);
            query.with(org.springframework.data.domain.Sort.by(
                org.springframework.data.domain.Sort.Direction.DESC, "msgCreateTime"));

            query.skip((long) pageable.getPageSize() * pageable.getPageNumber());
            query.limit(pageable.getPageSize());

            List<ImC2CMsgRecordMongo> mongoRecords = mongoTemplate.find(query, ImC2CMsgRecordMongo.class);
            long total = mongoTemplate.count(query.skip(-1).limit(-1), ImC2CMsgRecordMongo.class);

            List<ImC2CMsgRecordES> esRecords = mongoRecords.stream()
                .map(this::convertMongoToES)
                .collect(java.util.stream.Collectors.toList());

            log.debug("MongoDB分页查询完成 - chatId: {}, msgStatus: {}, 结果数: {}, 总数: {}",
                chatId, msgStatus, esRecords.size(), total);

            return new org.springframework.data.domain.PageImpl<>(esRecords, pageable, total);

        } catch (Exception e) {
            log.error("MongoDB分页查询失败 - chatId: {}, msgStatus: {}", chatId, msgStatus, e);
            return org.springframework.data.domain.Page.empty();
        }
    }

    /**
     * 复合查询（分页）
     */
    @Override
    public org.springframework.data.domain.Page<ImC2CMsgRecordES> queryComplex(
            String chatId, String fromUserId, String toUserId,
            String content, Integer msgStatus, Long startTime, Long endTime,
            String participantUserId, org.springframework.data.domain.Pageable pageable) {
        log.debug("MongoDB分页查询（复合） - chatId: {}, fromUserId: {}, toUserId: {}, content: {}, msgStatus: {}, startTime: {}, endTime: {}, participantUserId: {}",
            chatId, fromUserId, toUserId, content, msgStatus, startTime, endTime, participantUserId);

        try {
            // 构建查询条件
            Criteria criteria = new Criteria();

            if (StringUtils.isNotBlank(chatId)) {
                criteria = Criteria.where("chatId").is(chatId);
            }

            if (StringUtils.isNotBlank(fromUserId)) {
                criteria = criteria.and("fromUserId").is(fromUserId);
            }

            if (StringUtils.isNotBlank(toUserId)) {
                criteria = criteria.and("toUserId").is(toUserId);
            }

            if (StringUtils.isNotBlank(content)) {
                criteria = criteria.and("msgContent").regex(Pattern.quote(content), "i"); // Pattern.quote防ReDoS
            }

            if (msgStatus != null) {
                criteria = criteria.and("msgStatus").is(msgStatus);
            }

            if (startTime != null && endTime != null) {
                criteria = criteria.and("msgCreateTime").gte(startTime).lte(endTime);
            } else if (startTime != null) {
                criteria = criteria.and("msgCreateTime").gte(startTime);
            } else if (endTime != null) {
                criteria = criteria.and("msgCreateTime").lte(endTime);
            }

            // SEC-11: 参与者 OR 谓词下推查询条件（fromUserId=me OR toUserId=me），无界复合查询同样限定
            criteria = criteria.orOperator(
                Criteria.where("fromUserId").is(participantUserId),
                Criteria.where("toUserId").is(participantUserId));

            Query query = new Query(criteria);
            query.with(org.springframework.data.domain.Sort.by(
                org.springframework.data.domain.Sort.Direction.DESC, "msgCreateTime"));

            query.skip((long) pageable.getPageSize() * pageable.getPageNumber());
            query.limit(pageable.getPageSize());

            List<ImC2CMsgRecordMongo> mongoRecords = mongoTemplate.find(query, ImC2CMsgRecordMongo.class);
            long total = mongoTemplate.count(query.skip(-1).limit(-1), ImC2CMsgRecordMongo.class);

            List<ImC2CMsgRecordES> esRecords = mongoRecords.stream()
                .map(this::convertMongoToES)
                .collect(java.util.stream.Collectors.toList());

            log.debug("MongoDB分页查询完成（复合） - 结果数: {}, 总数: {}", esRecords.size(), total);

            return new org.springframework.data.domain.PageImpl<>(esRecords, pageable, total);

        } catch (Exception e) {
            log.error("MongoDB分页查询失败（复合）", e);
            return org.springframework.data.domain.Page.empty();
        }
    }

    /**
     * 将 MongoDB 实体转换为 ES 实体
     */
    private ImC2CMsgRecordES convertMongoToES(ImC2CMsgRecordMongo mongoRecord) {
        if (mongoRecord == null) {
            return null;
        }

        ImC2CMsgRecordES esRecord = new ImC2CMsgRecordES();
        esRecord.setId(mongoRecord.getId());
        esRecord.setRowkey(mongoRecord.getId());
        esRecord.setChatId(mongoRecord.getChatId());
        esRecord.setMsgId(mongoRecord.getMsgId());
        esRecord.setFromUserId(mongoRecord.getFromUserId());
        esRecord.setToUserId(mongoRecord.getToUserId());
        esRecord.setMsgFormat(mongoRecord.getMsgFormat());
        esRecord.setMsgContent(mongoRecord.getMsgContent());
        esRecord.setMsgCreateTime(mongoRecord.getMsgCreateTime());
        esRecord.setMsgStatus(mongoRecord.getMsgStatus());
        esRecord.setRetryCount(mongoRecord.getRetryCount());
        esRecord.setWithdrawFlag(mongoRecord.getWithdrawFlag());

        // 转换时间
        if (mongoRecord.getCreateTime() != null) {
            esRecord.setCreateTime(java.time.LocalDateTime.ofInstant(
                mongoRecord.getCreateTime().toInstant(),
                java.time.ZoneId.systemDefault()
            ));
        }

        if (mongoRecord.getUpdateTime() != null) {
            esRecord.setUpdateTime(java.time.LocalDateTime.ofInstant(
                mongoRecord.getUpdateTime().toInstant(),
                java.time.ZoneId.systemDefault()
            ));
        }

        return esRecord;
    }
}
