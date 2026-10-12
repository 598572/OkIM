-- 健康管理模块 数据库初始化脚本

-- 用药记录表
CREATE TABLE IF NOT EXISTS `health_medication` (
    `id` BIGINT AUTO_INCREMENT PRIMARY KEY COMMENT '主键',
    `user_id` BIGINT NOT NULL COMMENT '用户ID',
    `medicine_name` VARCHAR(128) NOT NULL COMMENT '药品名称',
    `dosage` VARCHAR(64) NOT NULL COMMENT '剂量',
    `frequency` VARCHAR(32) NOT NULL DEFAULT 'daily' COMMENT '服药频率：daily/weekly',
    `time_points` VARCHAR(512) DEFAULT NULL COMMENT '服药时间点（JSON格式）：["08:00","20:00"]',
    `start_date` DATE NOT NULL COMMENT '开始日期',
    `end_date` DATE DEFAULT NULL COMMENT '结束日期',
    `status` INT NOT NULL DEFAULT 1 COMMENT '状态：1-使用中，0-已停用',
    `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
    `updated_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
    INDEX `idx_user_id` (`user_id`),
    INDEX `idx_status` (`status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='用药记录表';

-- 健康数据记录表
CREATE TABLE IF NOT EXISTS `health_record` (
    `id` BIGINT AUTO_INCREMENT PRIMARY KEY COMMENT '主键',
    `user_id` BIGINT NOT NULL COMMENT '用户ID',
    `record_type` VARCHAR(32) NOT NULL COMMENT '记录类型：blood_pressure/blood_sugar/heart_rate/weight',
    `value` DECIMAL(10,2) NOT NULL COMMENT '记录值',
    `unit` VARCHAR(32) DEFAULT NULL COMMENT '单位',
    `record_time` DATETIME NOT NULL COMMENT '记录时间',
    `note` VARCHAR(512) DEFAULT NULL COMMENT '备注',
    `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
    INDEX `idx_user_id` (`user_id`),
    INDEX `idx_record_type` (`record_type`),
    INDEX `idx_record_time` (`record_time`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='健康数据记录表';

-- SOS紧急呼叫记录表
CREATE TABLE IF NOT EXISTS `sos_record` (
    `id` BIGINT AUTO_INCREMENT PRIMARY KEY COMMENT '主键',
    `user_id` BIGINT NOT NULL COMMENT '用户ID',
    `latitude` DECIMAL(10,7) DEFAULT NULL COMMENT '纬度',
    `longitude` DECIMAL(10,7) DEFAULT NULL COMMENT '经度',
    `contact_user_id` BIGINT DEFAULT NULL COMMENT '紧急联系人用户ID',
    `status` VARCHAR(32) NOT NULL DEFAULT 'calling' COMMENT '状态：calling/answered/cancelled/false_alarm',
    `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
    INDEX `idx_user_id` (`user_id`),
    INDEX `idx_status` (`status`),
    INDEX `idx_created_at` (`created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='SOS紧急呼叫记录表';
