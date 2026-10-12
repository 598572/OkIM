-- IM 消息助手个人待办（第12章 CH12-C）
-- 待办候选生成成功不等于待办已创建；确认保存走同一 MySQL 事务 + 幂等键（开发方案 §6.3）。

CREATE TABLE IF NOT EXISTS `im_assistant_todo` (
    `id`                 BIGINT UNSIGNED NOT NULL COMMENT '待办ID',
    `user_id`            VARCHAR(64)     NOT NULL COMMENT '归属用户（个人待办）',
    `task_id`            BIGINT UNSIGNED NOT NULL COMMENT '来源任务（候选抽取任务）',
    `draft_id`           VARCHAR(64)     NOT NULL COMMENT '候选草稿ID（Python 生成）',
    `content_hash`       VARCHAR(64)     NOT NULL COMMENT '草稿内容哈希（同候选重复确认幂等判定）',
    `item`               VARCHAR(512)    NOT NULL COMMENT '事项（用户确认后内容）',
    `owner_evidence`     VARCHAR(512)    DEFAULT NULL COMMENT '负责人依据（原消息ID/说明，无则为空）',
    `deadline_ms`        BIGINT          DEFAULT NULL COMMENT '期限（无明确期限为 NULL，不补写）',
    `evidence_msg_id`    VARCHAR(64)     DEFAULT NULL COMMENT '依据原消息ID',
    `status`             VARCHAR(16)     NOT NULL DEFAULT 'OPEN' COMMENT 'OPEN / DONE / CANCELLED',
    `created_at`         DATETIME(3)     NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    `updated_at`         DATETIME(3)     NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_task_draft` (`task_id`, `draft_id`),
    KEY `idx_user_status` (`user_id`, `status`, `created_at`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_general_ci COMMENT ='IM消息助手个人待办表';
