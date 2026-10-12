-- ============================================================
-- 用户手动状态（user-status-sync）
-- 一次性人工执行：ALTER 加列，幂等（已存在列会报错，属预期）
-- 执行对象：im_user（用户表）
-- 说明：手动状态与连接在线分离——0=在线/1=忙碌/2=睡觉/3=追剧中/4=学习中/5=离线；
--       DEFAULT 0 保证老数据/未设置用户视为「在线」；
--       展示优先级在服务端 findFriendList 组装时定调（手动非默认优先，连接兜底）
-- 关联代码：ImUserDO.userStatus / UserProfileVO.userStatus / FriendInfoVO.userStatus
--          UserProfileServiceImpl.updateUserProfile / ImFriendServiceImpl.findFriendList
-- ============================================================

ALTER TABLE im_user
    ADD COLUMN user_status tinyint NOT NULL DEFAULT 0 COMMENT '手动状态 0在线/1忙碌/2睡觉/3追剧中/4学习中/5离线' AFTER person_sign;
