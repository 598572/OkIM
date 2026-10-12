package com.xzll.console.entity.mongo;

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
import java.util.Date;

/**
 * @Author: hzz
 * @Date: 2026/04/28
 * @Description: 群聊消息记录 MongoDB 实体类（im-console 查询用）
 *
 * 存储说明：
 * - 集合名称: im_group_msg_record
 * - 主键(_id): chatId_msgId 格式
 * - 分片键: chatId（哈希分片）
 */
@Data
@Document(collection = "im_group_msg_record")
@Sharded(shardKey = { "chatId" }, shardingStrategy = ShardingStrategy.HASH)
@CompoundIndexes({
    @CompoundIndex(name = "idx_chatId_msgCreateTime", def = "{'chatId': 1, 'msgCreateTime': -1}"),
    @CompoundIndex(name = "idx_fromUserId_chatId_msgCreateTime", def = "{'fromUserId': 1, 'chatId': 1, 'msgCreateTime': -1}"),
    @CompoundIndex(name = "idx_groupId_chatId_msgCreateTime", def = "{'groupId': 1, 'chatId': 1, 'msgCreateTime': -1}"),
    // console 专属索引
    @CompoundIndex(name = "idx_chatId_msgStatus_msgCreateTime", def = "{'chatId': 1, 'msgStatus': 1, 'msgCreateTime': -1}"),
    @CompoundIndex(name = "idx_chatId_msgFormat_msgCreateTime", def = "{'chatId': 1, 'msgFormat': 1, 'msgCreateTime': -1}"),
    @CompoundIndex(name = "idx_chatId_withdrawFlag_msgCreateTime", def = "{'chatId': 1, 'withdrawFlag': 1, 'msgCreateTime': -1}"),
    @CompoundIndex(name = "idx_chatId_status_format_withdraw", def = "{'chatId': 1, 'msgStatus': 1, 'msgFormat': 1, 'withdrawFlag': 1, 'msgCreateTime': -1}")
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

    @Field("createTime")
    private Date createTime;

    @Field("updateTime")
    private Date updateTime;
}
