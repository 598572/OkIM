-- =============================================
-- 老年社交平台 - 话题种子数据（一次性执行）
-- 数据库: xzll_im_db_0
-- 表结构: 见 ddl/social_tables_ddl.sql 的 social_topic 建表语句
--
-- 执行方式（测试环境示例）：
--   mysql -h <mysql主机> -u <用户> -p xzll_im_db_0 < social_topic_seed.sql
--
-- 幂等说明：social_topic 无 title 唯一键，重复执行会插入重复数据；
-- 执行前可先 SELECT COUNT(*) FROM social_topic 确认是否已初始化。
-- =============================================

use xzll_im_db_0;

-- 话题表种子数据
INSERT INTO `social_topic`
    (`title`, `description`, `cover_url`, `post_count`, `status`, `start_date`, `end_date`)
VALUES
    ('科技', '聊聊人工智能、编程与数码产品', NULL, 0, 1, NULL, NULL),
    ('美食', '分享日常美食与探店心得', NULL, 0, 1, NULL, NULL),
    ('旅行', '记录旅途风景与出行攻略', NULL, 0, 1, NULL, NULL),
    ('运动', '健身打卡与运动经验交流', NULL, 0, 1, NULL, NULL),
    ('读书', '好书推荐与读书笔记分享', NULL, 0, 1, NULL, NULL);
