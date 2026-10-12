-- XZLL IM 消息收藏表
-- @Author: xiaomei (AI)
-- @Date: 2026/04/15

CREATE TABLE IF NOT EXISTS `im_msg_favorite` (
    `id` BIGINT NOT NULL COMMENT '主键ID（雪花算法）',
    `user_id` VARCHAR(64) NOT NULL COMMENT '收藏用户ID',
    `msg_id` VARCHAR(128) NOT NULL COMMENT '消息唯一ID',
    `from_user_id` VARCHAR(64) NOT NULL DEFAULT '' COMMENT '消息发送者ID',
    `to_user_id` VARCHAR(64) NOT NULL DEFAULT '' COMMENT '消息接收者ID/群ID',
    `chat_id` VARCHAR(128) NOT NULL DEFAULT '' COMMENT '会话ID',
    `msg_type` INT NOT NULL DEFAULT 1 COMMENT '消息类型：1=文本,2=图片,3=语音,4=视频,5=文件,10=系统',
    `msg_content` TEXT COMMENT '消息内容（冗余存储）',
    `group_id` VARCHAR(64) DEFAULT NULL COMMENT '群组ID（群聊消息收藏时填写）',
    `create_time` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '收藏时间',
    `update_time` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
    `del_flag` TINYINT NOT NULL DEFAULT 0 COMMENT '删除标记 0=正常 1=已删除',
    PRIMARY KEY (`id`),
    INDEX `idx_user_id` (`user_id`),
    INDEX `idx_user_msg` (`user_id`, `msg_id`),
    INDEX `idx_user_create_time` (`user_id`, `create_time` DESC)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='消息收藏表';
