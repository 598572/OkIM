-- IM 消息助手索引授权与索引作业表（第12章 CH12-B）
-- 授权（indexGrantId）由 Java 创建并绑定可见性边界；索引作业（indexJobId）绑定授权，
-- Python 不能自选会话建索引（开发方案 §7.1）。

CREATE TABLE IF NOT EXISTS `im_assistant_index_grant` (
    `id`              BIGINT UNSIGNED NOT NULL COMMENT '授权ID（indexGrantId）',
    `grant_type`      VARCHAR(16)     NOT NULL DEFAULT 'PERSONAL' COMMENT 'PERSONAL / GROUP_PUBLIC',
    `user_id`         VARCHAR(64)     NOT NULL COMMENT '个人授权：授权用户（可见性主体）',
    `chat_id`         VARCHAR(128)    NOT NULL COMMENT '会话ID',
    `chat_type`       VARCHAR(16)     NOT NULL COMMENT 'C2C / GROUP',
    `status`          VARCHAR(16)     NOT NULL DEFAULT 'ACTIVE' COMMENT 'ACTIVE / REVOKED',
    `visible_from_ms` BIGINT          NOT NULL DEFAULT 0 COMMENT '可见时间下界（个人=清空水位，群=启用时间）',
    `watermark_time_ms` BIGINT        NOT NULL DEFAULT 0 COMMENT '已索引水位（消息时间）',
    `watermark_msg_id`  VARCHAR(64)   DEFAULT NULL COMMENT '已索引水位（消息ID）',
    `revoked_at`      DATETIME(3)     DEFAULT NULL,
    `created_at`      DATETIME(3)     NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    `updated_at`      DATETIME(3)     NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_type_user_chat` (`grant_type`, `user_id`, `chat_id`),
    KEY `idx_chat_active` (`chat_id`, `status`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_general_ci COMMENT ='IM消息助手索引授权表';

CREATE TABLE IF NOT EXISTS `im_assistant_index_job` (
    `id`              BIGINT UNSIGNED NOT NULL COMMENT '作业ID（indexJobId）',
    `grant_id`        BIGINT UNSIGNED NOT NULL COMMENT '所属授权',
    `job_type`        VARCHAR(16)     NOT NULL COMMENT 'BACKFILL / REALTIME / INVALIDATE',
    `status`          VARCHAR(16)     NOT NULL DEFAULT 'PENDING' COMMENT 'PENDING/RUNNING/SUCCEEDED/FAILED',
    `dispatch_attempts` INT           NOT NULL DEFAULT 0,
    `next_dispatch_time` DATETIME(3)  DEFAULT NULL,
    `indexed_count`   INT             NOT NULL DEFAULT 0 COMMENT '已索引条数（Python 回报）',
    `error_msg`       VARCHAR(512)    DEFAULT NULL,
    `created_at`      DATETIME(3)     NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    `updated_at`      DATETIME(3)     NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    PRIMARY KEY (`id`),
    KEY `idx_grant_status` (`grant_id`, `status`),
    KEY `idx_dispatch` (`status`, `next_dispatch_time`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_general_ci COMMENT ='IM消息助手索引作业表';
