-- =====================================================
-- 群权限 - 添加全员禁言字段（feat-group-permissions / REQ-NEW-007 批次4）
-- 创建时间: 2026-08-08
-- 说明: 为 im_group 表添加 all_muted 字段以支持全员禁言开关
--       （0-关闭，1-开启）。
-- 实锤（连库 192.168.1.130/xzll_im_db_0，2026-08-08）：im_group 当前无 all_muted 列，需补。
-- 注意: im_group 建表 DDL 未纳入仓库，此为增量迁移，部署时人工执行。
--       执行前请先 `SHOW COLUMNS FROM im_group` 核对 all_muted 是否已存在；若已存在则跳过。
-- =====================================================

USE xzll_im_db_0;

ALTER TABLE im_group
ADD COLUMN all_muted TINYINT NOT NULL DEFAULT 0 COMMENT '全员禁言：0-关闭，1-开启' AFTER group_type;
