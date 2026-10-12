-- ============================================================
-- 好友备注（REQ-NEW-003 备注部分）
-- 一次性人工执行：ALTER 加列，幂等（已存在列会报错，属预期）
-- 执行对象：im_friend_relation（好友关系表）
-- 说明：备注是单向的，仅存在于 userId 视角（我的好友备注），
--       因此不需要双向写；空备注（NULL）表示未设置。
-- 关联代码：ImFriendRelation.remark / FriendInfoVO.remark
--          ImFriendController POST /api/friend/remark/update
-- ============================================================

ALTER TABLE im_friend_relation
    ADD COLUMN remark varchar(100) NULL COMMENT '好友备注' AFTER friend_id;
