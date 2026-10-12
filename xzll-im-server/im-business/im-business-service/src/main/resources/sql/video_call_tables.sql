-- =============================================
-- 好享聊 - 音视频通话功能数据库表
-- =============================================

-- ---------------------------------------------
-- 1. 视频通话会话表
-- ---------------------------------------------
DROP TABLE IF EXISTS `video_call_session`;
CREATE TABLE `video_call_session` (
    `id` bigint(20) NOT NULL AUTO_INCREMENT COMMENT '主键 ID',
    `call_id` varchar(64) NOT NULL COMMENT '通话ID（唯一标识）',
    `caller_id` varchar(32) NOT NULL COMMENT '呼叫人 ID',
    `callee_id` varchar(32) DEFAULT NULL COMMENT '被呼叫人 ID（群通话无单一被叫，可为空）',
    `group_id` varchar(64) DEFAULT NULL COMMENT '群组 ID（群通话时填，c2c 时为空）',
    `room_name` varchar(128) DEFAULT NULL COMMENT 'LiveKit房间名',
    `media_type` tinyint(4) NOT NULL DEFAULT '1' COMMENT '媒体类型：1-视频，2-语音',
    `scene` tinyint(4) NOT NULL DEFAULT '1' COMMENT '通话场景：1-c2c 单聊，2-group 群聊',
    `status` tinyint(4) NOT NULL DEFAULT '0' COMMENT '状态：0-呼叫中，1-通话中，2-已结束，3-无人接听，4-已拒绝',
    `start_time` datetime DEFAULT NULL COMMENT '开始时间',
    `end_time` datetime DEFAULT NULL COMMENT '结束时间',
    `duration` int(11) DEFAULT NULL COMMENT '通话时长（秒）',
    `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
    `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_call_id` (`call_id`),
    KEY `idx_caller_id` (`caller_id`),
    KEY `idx_callee_id` (`callee_id`),
    KEY `idx_group_id` (`group_id`),
    KEY `idx_status` (`status`),
    KEY `idx_create_time` (`create_time`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='音视频通话会话表';

-- ---------------------------------------------
-- 2. 视频通话成员表（预留群聊扩展）
-- ---------------------------------------------
DROP TABLE IF EXISTS `video_call_member`;
CREATE TABLE `video_call_member` (
    `id` bigint(20) NOT NULL AUTO_INCREMENT COMMENT '主键 ID',
    `call_id` varchar(64) NOT NULL COMMENT '通话ID',
    `user_id` varchar(32) NOT NULL COMMENT '用户 ID',
    `role` tinyint(4) NOT NULL COMMENT '角色：1-呼叫人，2-被呼叫人',
    `status` tinyint(4) NOT NULL DEFAULT '0' COMMENT '状态：0-待接听，1-已接听(在线)，2-已拒绝，3-已离开',
    `reason` tinyint(4) DEFAULT NULL COMMENT '个人拒绝原因：1-手动拒接，2-忙线（与 session 级 reason 区分）',
    `join_time` datetime DEFAULT NULL COMMENT '加入时间',
    `leave_time` datetime DEFAULT NULL COMMENT '离开时间',
    `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_call_user` (`call_id`, `user_id`),
    KEY `idx_call_id` (`call_id`),
    KEY `idx_user_id` (`user_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='音视频通话成员表';

-- =============================================
-- 增量迁移（feat-call-group）：现网表已存在时用以下 ALTER，不要 DROP 重建丢数据
-- 新环境直接用上面的 CREATE 即可（已含全部字段）。部署时由 im-ops 人工执行。
-- =============================================

-- video_call_session 加群通话字段
ALTER TABLE `video_call_session`
    MODIFY COLUMN `callee_id` varchar(32) DEFAULT NULL COMMENT '被呼叫人 ID（群通话无单一被叫，可为空）',
    ADD COLUMN `group_id` varchar(64) DEFAULT NULL COMMENT '群组 ID（群通话时填，c2c 时为空）' AFTER `callee_id`,
    ADD COLUMN `scene` tinyint(4) NOT NULL DEFAULT '1' COMMENT '通话场景：1-c2c 单聊，2-group 群聊' AFTER `media_type`,
    ADD INDEX `idx_group_id` (`group_id`);

-- video_call_member 加 unique + reason，status 注释扩值
ALTER TABLE `video_call_member`
    MODIFY COLUMN `status` tinyint(4) NOT NULL DEFAULT '0' COMMENT '状态：0-待接听，1-已接听(在线)，2-已拒绝，3-已离开',
    ADD COLUMN `reason` tinyint(4) DEFAULT NULL COMMENT '个人拒绝原因：1-手动拒接，2-忙线（与 session 级 reason 区分）' AFTER `status`,
    ADD UNIQUE INDEX `uk_call_user` (`call_id`, `user_id`);
