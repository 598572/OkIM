-- IM 消息助手群启用配置（第12章 CH12-D）
-- 只有群主/管理员可启用；机器人成员关系随启用建立；停用后不再受理新请求并停止发布。

CREATE TABLE IF NOT EXISTS `im_assistant_group_config` (
    `id`            BIGINT UNSIGNED NOT NULL COMMENT '配置ID',
    `group_id`      VARCHAR(64)     NOT NULL COMMENT '群ID',
    `enabled`       TINYINT         NOT NULL DEFAULT 0 COMMENT '0-停用 1-启用',
    `enabled_by`    VARCHAR(64)     NOT NULL COMMENT '启用人（群主/管理员）',
    `bot_user_id`   VARCHAR(64)     NOT NULL COMMENT '机器人用户ID（真实用户行，不可正常登录）',
    `enabled_at_ms` BIGINT          NOT NULL COMMENT '启用时间（群公开索引可见下界）',
    `disabled_at`   DATETIME(3)     DEFAULT NULL,
    `created_at`    DATETIME(3)     NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    `updated_at`    DATETIME(3)     NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_group` (`group_id`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_general_ci COMMENT ='IM消息助手群启用配置表';
