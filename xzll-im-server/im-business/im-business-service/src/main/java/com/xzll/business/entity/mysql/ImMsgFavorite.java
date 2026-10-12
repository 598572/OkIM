package com.xzll.business.entity.mysql;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * @Author: xiaomei (AI)
 * @Date: 2026/04/15
 * @Description: 消息收藏表实体 — 用户收藏的消息记录
 */
@Data
@TableName("im_msg_favorite")
public class ImMsgFavorite implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 主键ID（雪花算法）
     */
    @TableId(type = IdType.ASSIGN_ID)
    private Long id;

    /**
     * 收藏用户ID
     */
    private String userId;

    /**
     * 消息ID（原始消息的唯一标识）
     */
    private String msgId;

    /**
     * 消息发送者ID
     */
    private String fromUserId;

    /**
     * 消息接收者ID（C2C场景）/ 群ID（群聊场景）
     */
    private String toUserId;

    /**
     * 会话ID
     */
    private String chatId;

    /**
     * 消息类型：1=文本, 2=图片, 3=语音, 4=视频, 5=文件, 10=系统消息
     */
    private Integer msgType;

    /**
     * 消息内容（冗余存储，用于列表快速展示）
     */
    private String msgContent;

    /**
     * 群组ID（群聊消息收藏时填写，C2C为null）
     */
    private String groupId;

    /**
     * 创建时间（收藏时间）
     */
    private LocalDateTime createTime;

    /**
     * 更新时间
     */
    private LocalDateTime updateTime;

    /**
     * 删除标记 0=正常 1=已删除
     */
    private Integer delFlag;
}
