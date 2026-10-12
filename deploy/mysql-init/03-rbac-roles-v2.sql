-- ============================================================
-- SEC-22/06a RBAC 资源表补全 v2（自校验版，round 7 全量实施）
-- 执行人：lead（MySQL 业务库 xzll_im_db_0）
--
-- 背景诊断（gateway 日志 24h 实测 NORULE 清单，均为 USER 族业务路径）：
--   /im-business/api/chat/group/history (56) / /api/group/members/{id} (23)
--   /im-social/social/discovery/location (16) / /api/call/video/history (8)
--   /im-social/social/post/list (4) / /api/msg/favorite/list (2)
--   /api/c2c/msg/from/{uid} (3)
-- 上述路径全部落在业务 Controller 族内；v1 通配 INSERT 未生效于 Redis
-- （im-auth 重启后 Redis=180 键仍无通配键，判定 DB 中无 v1 通配行）。
-- 本版以「先 DELETE 后 INSERT + 尾部自检」消除幂等性歧义。
--
-- 角色值语义（与代码强制对齐，勿改）：
--   auth 写入 JWT authorities 与本表 roles 值逐字相等（均无前缀）；
--   网关转换器与 AuthorizationManager 各加一次 "ROLE_" 前缀相互抵消。
--   普通用户 authority="USER"，管理员（im_admin_user 成员）="ADMIN"。
-- ============================================================

-- ---------- STEP 0: 备份 ----------
CREATE TABLE IF NOT EXISTS im_resource_role_bak_20260924 AS
SELECT * FROM im_resource_role;

-- ---------- STEP 1: 清理 v1 可能残留的 USER 通配行（幂等） ----------
DELETE FROM im_resource_role
WHERE roles = 'USER'
  AND resource_path IN (
    '/im-business/api/chat/**','/im-business/api/friend/**','/im-business/api/group/**',
    '/im-business/api/checkin/**','/im-business/api/conversation/**','/im-business/api/file/**',
    '/im-business/api/c2c/msg/**','/im-business/api/message/**','/im-business/api/msg/favorite/**',
    '/im-business/api/notification/**','/im-business/api/plaza/**','/im-business/api/push/**',
    '/im-business/api/call/video/**','/im-business/api/livekit/**','/im-business/api/user/**',
    '/im-social/health/**','/im-social/social/**','/im-auth/api/device/**','/im-auth/oauth/**',
    '/im-auth/user/update','/im-auth/user/change-password');

-- ---------- STEP 2: ADMIN 既有条目角色值统一（幂等） ----------
UPDATE im_resource_role SET roles = 'ADMIN', update_time = NOW()
WHERE roles IN ('ADMIN','ROLE_ADMIN','admin','ROLE_admin','');
DELETE FROM im_resource_role WHERE roles IS NULL OR roles = '';  -- 清理 1 条空 roles 坏行

-- ---------- STEP 3: USER 族全量重写（21 条通配，幂等） ----------
INSERT INTO im_resource_role (resource_path, resource_name, roles, description, status, create_time, update_time) VALUES
('/im-business/api/chat/**',          '会话操作',           'USER', 'SEC-22 RBAC: lastChatList/clearUnread/delete/c2c-history/group-history', 1, NOW(), NOW()),
('/im-business/api/friend/**',        '好友操作',           'USER', 'SEC-22 RBAC', 1, NOW(), NOW()),
('/im-business/api/group/**',         '群组操作',           'USER', 'SEC-22 RBAC: 创建/成员/列表/dissolve（业务层群主校验兜底）', 1, NOW(), NOW()),
('/im-business/api/checkin/**',       '签到',               'USER', 'SEC-22 RBAC', 1, NOW(), NOW()),
('/im-business/api/conversation/**',  '会话设置',           'USER', 'SEC-22 RBAC', 1, NOW(), NOW()),
('/im-business/api/file/**',          '文件上传下载',       'USER', 'SEC-22 RBAC', 1, NOW(), NOW()),
('/im-business/api/c2c/msg/**',       '单聊消息查询',       'USER', 'SEC-22 RBAC: 归属校验见批 3b；datasource 精确规则 ADMIN 优先', 1, NOW(), NOW()),
('/im-business/api/message/**',       '消息三族/转发/撤回', 'USER', 'SEC-22 RBAC', 1, NOW(), NOW()),
('/im-business/api/msg/favorite/**',  '消息收藏',           'USER', 'SEC-22 RBAC', 1, NOW(), NOW()),
('/im-business/api/notification/**',  '通知设置',           'USER', 'SEC-22 RBAC', 1, NOW(), NOW()),
('/im-business/api/plaza/**',         '广场',               'USER', 'SEC-22 RBAC', 1, NOW(), NOW()),
('/im-business/api/push/**',          '推送',               'USER', 'SEC-22 RBAC', 1, NOW(), NOW()),
('/im-business/api/call/video/**',    '音视频通话',         'USER', 'SEC-22 RBAC', 1, NOW(), NOW()),
('/im-business/api/livekit/**',       'LiveKit 入房 Token', 'USER', 'SEC-22 RBAC（身份收敛见批 3b）', 1, NOW(), NOW()),
('/im-business/api/user/**',          '用户信息',           'USER', 'SEC-22 RBAC: 搜索/批量/个人资料', 1, NOW(), NOW()),
('/im-social/health/**',              '健康模块',           'USER', 'SEC-22 RBAC（归属校验见批 3b）', 1, NOW(), NOW()),
('/im-social/social/**',              '社交模块',           'USER', 'SEC-22 RBAC: 圈子/活动/动态/话题/问候/文件/发现', 1, NOW(), NOW()),
('/im-auth/api/device/**',            '设备管理（本人）',   'USER', 'SEC-22 RBAC（直连受 SEC-24 密钥保护）', 1, NOW(), NOW()),
('/im-auth/oauth/**',                 'OAuth 端点',         'USER', 'SEC-22 RBAC: token/refresh 为白名单不受约束；logout/validate 兜底', 1, NOW(), NOW()),
('/im-auth/user/update',              '更新个人信息',       'USER', 'SEC-22 RBAC 精确规则', 1, NOW(), NOW()),
('/im-auth/user/change-password',     '修改密码',           'USER', 'SEC-22 RBAC 精确规则（凭据走 body 批 4 SEC-16）', 1, NOW(), NOW());

-- ---------- STEP 4: ADMIN 族补全（幂等：先删后插） ----------
DELETE FROM im_resource_role WHERE resource_path IN (
  '/im-auth/api/resource/**','/im-auth/internal/test-data/**',
  '/im-business/api/server-ack-simple/**','/im-business/api/c2c/msg/datasource',
  '/im-auth/user/delete');
INSERT INTO im_resource_role (resource_path, resource_name, roles, description, status, create_time, update_time) VALUES
('/im-auth/api/resource/**',              '资源权限管理',    'ADMIN', 'SEC-22 RBAC: 资源规则增删改查/刷新', 1, NOW(), NOW()),
('/im-auth/internal/test-data/**',        '压测数据入口',    'ADMIN', 'SEC-22 RBAC: 另有三条件 fail-closed gate', 1, NOW(), NOW()),
('/im-business/api/server-ack-simple/**', '服务端 ACK 监控', 'ADMIN', 'SEC-22 RBAC: 2 端点', 1, NOW(), NOW()),
('/im-business/api/c2c/msg/datasource',   '数据源信息',      'ADMIN', 'SEC-22 RBAC: 精确规则优先于 USER 通配', 1, NOW(), NOW()),
('/im-auth/user/delete',                  '删除用户',        'ADMIN', 'SEC-22 RBAC: 危险操作仅管理员', 1, NOW(), NOW());

-- ---------- STEP 5: 自检（执行后必须逐条核对并回传结果） ----------
-- 5.1 角色分布（预期：ADMIN≈160，USER=21，无空值）
SELECT roles, COUNT(*) AS cnt FROM im_resource_role WHERE status = 1 GROUP BY roles;
-- 5.2 全部 USER 通配键在库（预期返回 21）
SELECT COUNT(*) AS user_wildcards FROM im_resource_role
 WHERE roles = 'USER' AND resource_path LIKE '%/**';
-- 5.3 空角色坏行（预期 0）
SELECT COUNT(*) AS empty_roles FROM im_resource_role
 WHERE roles IS NULL OR roles = '';
-- 5.4 管理五族（预期 5 行全 ADMIN）
SELECT resource_path, roles FROM im_resource_role WHERE resource_path IN (
  '/im-auth/api/resource/**','/im-auth/internal/test-data/**',
  '/im-business/api/server-ack-simple/**','/im-business/api/c2c/msg/datasource','/im-auth/user/delete');

-- ---------- STEP 6: 缓存重建（SQL 执行后必须，二选一） ----------
-- 方式 A：POST /im-auth/api/resource/refresh（需 ADMIN JWT——若全员 USER 可用方式 B）
-- 方式 B：重启 im-auth（ResourceServiceImpl 启动全量加载 DB→Redis，已实证生效）
--   bash deploy.sh restart im-auth
-- 重建后核验（132 机器）：
--   redis-cli -h 127.0.0.1 -p 6379 -a '<REDIS密码>' HGET AUTH:RESOURCE_ROLES_MAP '/im-business/api/chat/**'
--   预期返回 ["USER"]（数组 JSON 形态）
