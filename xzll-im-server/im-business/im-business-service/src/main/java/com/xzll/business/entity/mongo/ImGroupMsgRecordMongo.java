package com.xzll.business.entity.mongo;

import lombok.Data;
import org.springframework.data.annotation.Id;
import org.springframework.data.mongodb.core.index.CompoundIndex;
import org.springframework.data.mongodb.core.index.CompoundIndexes;
import org.springframework.data.mongodb.core.index.HashIndexed;
import org.springframework.data.mongodb.core.index.Indexed;
import org.springframework.data.mongodb.core.mapping.Document;
import org.springframework.data.mongodb.core.mapping.Field;
import org.springframework.data.mongodb.core.mapping.Sharded;
import org.springframework.data.mongodb.core.mapping.ShardingStrategy;

import java.io.Serializable;
import java.time.ZoneId;
import java.util.Date;

/**
 * @Author: hzz
 * @Date: 2026/04/28
 * @Description: 群聊消息记录 MongoDB 实体类
 *
 * 存储说明：
 * - 集合名称: im_group_msg_record
 * - 主键(_id): 使用 chatId_msgId 格式，确保唯一性
 *
 * 分片设计：
 * - 分片键: chatId（哈希分片）
 * - 分片命令: sh.shardCollection("im_db.im_group_msg_record", { "chatId": "hashed" })
 */
@Data
@Document(collection = "im_group_msg_record")
@Sharded(shardKey = { "chatId" }, shardingStrategy = ShardingStrategy.HASH)
@CompoundIndexes({
    @CompoundIndex(name = "idx_chatId_msgCreateTime", def = "{'chatId': 1, 'msgCreateTime': -1}"),
    @CompoundIndex(name = "idx_fromUserId_chatId_msgCreateTime", def = "{'fromUserId': 1, 'chatId': 1, 'msgCreateTime': -1}"),
    @CompoundIndex(name = "idx_groupId_chatId_msgCreateTime", def = "{'groupId': 1, 'chatId': 1, 'msgCreateTime': -1}")
})
public class ImGroupMsgRecordMongo implements Serializable {

    private static final long serialVersionUID = 1L;

    @Id
    private String id;

    @Field("chatId")
    @HashIndexed
    private String chatId;

    @Field("msgId")
    @Indexed
    private String msgId;

    @Field("fromUserId")
    private String fromUserId;

    @Field("groupId")
    @Indexed
    private String groupId;

    @Field("clientMsgId")
    @Indexed
    private String clientMsgId;

    @Field("msgFormat")
    private Integer msgFormat;

    @Field("msgContent")
    private String msgContent;

    @Field("msgCreateTime")
    private Long msgCreateTime;

    @Field("msgStatus")
    private Integer msgStatus;

    @Field("retryCount")
    private Integer retryCount;

    @Field("withdrawFlag")
    private Integer withdrawFlag;

    @Field("memberCount")
    private Integer memberCount;

    @Field("groupName")
    private String groupName;

    @Field("fromNickname")
    private String fromNickname;

    @Field("fromAvatar")
    private String fromAvatar;

    /**
     * 被@的用户ID列表（fix-group-profile-at 批次C）
     */
    @Field("atUserIds")
    private java.util.List<String> atUserIds;

    /**
     * 是否@所有人（fix-group-profile-at 批次C）
     */
    @Field("atAll")
    private Boolean atAll;

    /**
     * 引用回复 - 被引用消息ID（雪花字符串，fix-chat-write-feedback 群聊链路）
     */
    @Field("replyToMsgId")
    private String replyToMsgId;

    /**
     * 引用回复 - 被引用消息内容摘要
     */
    @Field("replyToContent")
    private String replyToContent;

    /**
     * 引用回复 - 被引用消息发送者ID
     */
    @Field("replyToUserId")
    private String replyToUserId;

    /**
     * 引用回复 - 被引用消息发送者昵称
     */
    @Field("replyToNickname")
    private String replyToNickname;

    @Field("createTime")
    private Date createTime;

    @Field("updateTime")
    private Date updateTime;

    public void buildId() {
        this.id = this.chatId + "_" + this.msgId;
    }

    public com.xzll.business.entity.mysql.ImC2CMsgRecord toRecord() {
        com.xzll.business.entity.mysql.ImC2CMsgRecord record = new com.xzll.business.entity.mysql.ImC2CMsgRecord();
        record.setRowkey(this.id);
        record.setChatId(this.chatId);
        record.setMsgId(this.msgId);
        record.setFromUserId(this.fromUserId);
        record.setToUserId(this.groupId);
        record.setMsgFormat(this.msgFormat);
        record.setMsgContent(this.msgContent);
        record.setMsgCreateTime(this.msgCreateTime);
        record.setMsgStatus(this.msgStatus);
        record.setRetryCount(this.retryCount);
        record.setWithdrawFlag(this.withdrawFlag);
        if (this.createTime != null) {
            record.setCreateTime(this.createTime.toInstant().atZone(ZoneId.systemDefault()).toLocalDateTime());
        }
        if (this.updateTime != null) {
            record.setUpdateTime(this.updateTime.toInstant().atZone(ZoneId.systemDefault()).toLocalDateTime());
        }
        return record;
    }
}
