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
 * 群成员消息已读水位线（feat-group-read-count：群消息已读人数/名单）
 *
 * 存储说明：
 * - 集合名称: im_group_member_read_watermark
 * - 主键(_id): groupId_userId
 *
 * 语义：某成员在群内「已读到的最后一条消息 msgId」（雪花ID，时间主导、单调递增）。
 * 算某条消息 M 的已读人数 = count(groupId=X AND lastReadMsgId >= M.msgId AND userId != M.fromUserId)。
 *
 * 水位线只增不减（upsert 用 $max），契合「进页即读到最新位置」语义。
 * 替代旧的「任一成员 ACK 就把整条消息 msgStatus 置 4」(ImGroupMsgRecordMongoServiceImpl.updateGroupMsgAckStatus)
 * ——旧机制无法表达「谁读了/几个人读了」，本集合为群已读的唯一真相来源。
 */
@Data
@Document(collection = "im_group_member_read_watermark")
@CompoundIndexes({
    @CompoundIndex(name = "idx_groupId_userId", def = "{'groupId': 1, 'userId': 1}", unique = true),
    @CompoundIndex(name = "idx_groupId_lastReadMsgId", def = "{'groupId': 1, 'lastReadMsgId': 1}")
})
public class ImGroupMemberReadWatermark implements Serializable {

    private static final long serialVersionUID = 1L;

    @Id
    private String id;

    @Field("groupId")
    private String groupId;

    @Field("userId")
    private String userId;

    /**
     * 已读到的最后一条消息 msgId（雪花ID）。存 Long 便于数值比较，
     * 切勿用 String 字典序比较（位数变化会乱序）。
     */
    @Field("lastReadMsgId")
    private Long lastReadMsgId;

    @Field("updateTime")
    private Date updateTime;
}
