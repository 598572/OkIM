package com.xzll.business.entity.mongo;

import lombok.Data;
import org.springframework.data.annotation.Id;
import org.springframework.data.mongodb.core.index.CompoundIndex;
import org.springframework.data.mongodb.core.index.CompoundIndexes;
import org.springframework.data.mongodb.core.mapping.Document;
import org.springframework.data.mongodb.core.mapping.Field;

import java.io.Serializable;
import java.util.Date;

/**
 * ch08批B（R13 data-sync 持久补偿）：data-sync 事件发送失败补偿记录。
 *
 * 背景：RocketMqProducerWrap#sendClusterEventAsync 异步发送 data-sync 事件到 ES 同步 topic，
 * onException 时事件即丢失（此前仅 log.error，无任何落盘），ES 与 Mongo 出现永久性不一致。
 * 本集合是补偿的事实来源：发送失败先落表，由 DataSyncCompensationTask 定时重发，
 * 超过重试上限置 DEAD 等待人工/对账处理。
 *
 * 集合名: data_sync_dead_letter
 * 主键(_id): eventId（发送方在提交 MQ 前生成的 UUID，同一次提交的 onSuccess/onException 共用同一个 id）
 * 索引: {'status': 1, 'nextRetryAt': 1}（重发扫描 PENDING + nextRetryAt<=now）
 *
 * 纯数据模型，无任何行为；集合与索引的创建由主会话接线（DataSyncCompensationService#ensureIndexes 或 auto-index-creation）。
 */
@Data
@Document(collection = "data_sync_dead_letter")
@CompoundIndexes({
        @CompoundIndex(name = "idx_status_nextRetryAt", def = "{'status': 1, 'nextRetryAt': 1}")
})
public class DataSyncDeadLetter implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 事件唯一 id（UUID），_id 字段。同一次 sendClusterEventAsync 提交生命周期内不变。
     */
    @Id
    private String eventId;

    /**
     * ClusterEvent.clusterEventType（如 C2C_DATA_SYNC=50），重发时用于重建事件。
     */
    @Field("eventType")
    private Integer eventType;

    /**
     * 原始 topic。
     */
    @Field("topic")
    private String topic;

    /**
     * 顺序消息的负载均衡 id（C2C 场景为 chatId）。
     */
    @Field("balanceId")
    private String balanceId;

    /**
     * ClusterEvent.data 原文（JSON 字符串），重发时原样回放，不做二次序列化转换。
     */
    @Field("payloadJson")
    private String payloadJson;

    /**
     * 最近一次失败原因（异常 message 摘要）。
     */
    @Field("failReason")
    private String failReason;

    /**
     * 已失败次数：首次落表为 1，此后每失败一次 +1；> maxRetries 时置 DEAD。
     */
    @Field("retryCount")
    private Integer retryCount;

    /**
     * 状态：PENDING-待重发 / SENT-已成功 / DEAD-超过上限待人工。
     */
    @Field("status")
    private String status;

    /**
     * 下次重发时间（now + 指数退避）。
     */
    @Field("nextRetryAt")
    private Date nextRetryAt;

    @Field("createTime")
    private Date createTime;

    @Field("updateTime")
    private Date updateTime;
}
