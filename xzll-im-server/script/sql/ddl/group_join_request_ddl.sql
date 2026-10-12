-- 群广场入群申请表（ch7 微信级走查修复3：申请→群主审批→通知，最小闭环）
-- 库：xzll_im_db_0
CREATE TABLE IF NOT EXISTS `im_group_join_request` (
    `id`          BIGINT       NOT NULL AUTO_INCREMENT COMMENT '主键',
    `request_id`  VARCHAR(64)  NOT NULL COMMENT '申请ID（UUID）',
    `group_id`    VARCHAR(64)  NOT NULL COMMENT '目标群ID',
    `user_id`     VARCHAR(64)  NOT NULL COMMENT '申请人用户ID',
    `message`     VARCHAR(255) DEFAULT NULL COMMENT '申请留言（可空）',
    `status`      TINYINT      NOT NULL DEFAULT 0 COMMENT '状态：0-待审核，1-已同意，2-已拒绝',
    `handle_time` DATETIME     DEFAULT NULL COMMENT '处理时间',
    `create_time` DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
    `update_time` DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_request_id` (`request_id`),
    KEY `idx_group_status` (`group_id`, `status`),
    KEY `idx_user` (`user_id`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '群广场入群申请表';
-- 说明：同一 (group_id, user_id) 的待审防重由代码校验（status=0 时拒绝重复提交），
-- 不加唯一索引是为了保留历史已同意/已拒绝记录。
