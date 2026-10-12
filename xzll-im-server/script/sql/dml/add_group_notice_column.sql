-- =====================================================
-- 群资料/群公告 - 添加群公告字段
-- 创建时间: 2026-08-07
-- 说明: 为 im_group 表添加 notice 字段以支持群公告可编辑/保存/展示
--       （fix-group-profile-at / REQ-FIX-003 批次A）
-- 注意: im_group 建表 DDL 未纳入仓库，此为增量迁移，部署时人工执行
-- =====================================================

USE xzll_im_db_0;

-- 添加群公告字段（置于 group_desc 之后，与实体字段顺序一致）
ALTER TABLE im_group
ADD COLUMN notice VARCHAR(1000) DEFAULT NULL COMMENT '群公告' AFTER group_desc;
