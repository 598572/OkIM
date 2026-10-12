-- =====================================================
-- 打卡记录表（ch7 plan-discover-ext D3 一起打卡 · 轻后端）
-- 创建时间: 2026-08-20
-- 用途：打卡页「今日状态查询/打卡/取消打卡/好友今日打卡数」
-- 唯一键 user_id + habit_key + checkin_date 保证同人同习惯同日仅一条（防重复打卡）
-- =====================================================
CREATE TABLE `checkin_record` (
    `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
    `user_id` varchar(64) NOT NULL COMMENT '用户ID',
    `habit_key` varchar(32) NOT NULL COMMENT '习惯标识：sleep-早睡/fitness-健身/reading-阅读',
    `checkin_date` date NOT NULL COMMENT '打卡日期（本地日期）',
    `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_user_habit_date` (`user_id`, `habit_key`, `checkin_date`),
    KEY `idx_habit_date` (`habit_key`, `checkin_date`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='打卡记录表';
