-- =============================================================
-- 朋友圈「仅好友可见」权限改造 DDL（一次性人工执行）
--
-- 执行库：xzll_im_db_0（测试环境 192.168.1.130，凭据见 .claude/env/topology.yaml）
-- 执行前请备份 social_post 表；执行后重启/新发布 im-social 生效
--
-- 字段语义：visibility = 0 仅好友可见（默认）/ 1 公开 / 2 仅自己可见（仅作者本人可见）
-- 已有数据自动落默认值 0（仅好友可见），无需回填
-- =============================================================

ALTER TABLE `social_post`
    ADD COLUMN `visibility` tinyint NOT NULL DEFAULT 0 COMMENT '可见性: 0仅好友可见(默认) 1公开 2仅自己可见' AFTER `post_type`;
