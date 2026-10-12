-- ============================================================
-- SEC-22/06a RBAC 角色值统一 + 资源表全量覆盖（round 7 终版）
-- 由 lead 在部署窗口于 MySQL 执行（business 库）；执行前备份：
--   CREATE TABLE im_resource_role_bak_20260924 AS SELECT * FROM im_resource_role;
-- 执行后必须刷新网关资源缓存：
--   POST /im-auth/api/resource/refresh（ADMIN）或重启 im-auth（ResourceServiceImpl 启动加载）
-- 角色值语义（与代码强制对齐，勿改）：
--   auth 写入 JWT authorities 与本表 roles 值逐字相等（均无前缀）；
--   网关转换器与 AuthorizationManager 各加一次 "ROLE_" 前缀相互抵消。
--   普通用户 authority="USER"，管理员 authority="ADMIN"（im_admin_user 表成员）。
-- ============================================================

-- ---------- PART 1: 既有 157 条角色值统一（全 ADMIN 保持，仅修形态） ----------
UPDATE im_resource_role SET roles = 'ADMIN', update_time = NOW()
WHERE roles IN ('ADMIN', 'ROLE_ADMIN', 'admin', 'ROLE_admin');

-- ---------- PART 2: USER 族（业务操作路径，通配按 Controller 族） ----------
-- 说明：同一表内"精确匹配优先于通配"（AuthorizationManager 先精确后通配），
--       因此 /api/c2c/msg/datasource 的 ADMIN 精确规则优先于下方 USER 通配。
REPLACE INTO im_resource_role (resource_path, resource_name, roles, description, status, create_time, update_time) VALUES
('/im-business/api/chat/**',          '会话操作',            'USER', 'SEC-22 RBAC: 最近会话/清除未读/删除会话/历史', 1, NOW(), NOW()),
('/im-business/api/friend/**',        '好友操作',            'USER', 'SEC-22 RBAC: 好友申请/列表/删除/拉黑', 1, NOW(), NOW()),
('/im-business/api/group/**',         '群组操作',            'USER', 'SEC-22 RBAC: 群创建/成员/列表/解散（解散由业务层群主校验兜底）', 1, NOW(), NOW()),
('/im-business/api/checkin/**',       '签到',                'USER', 'SEC-22 RBAC', 1, NOW(), NOW()),
('/im-business/api/conversation/**',  '会话设置',            'USER', 'SEC-22 RBAC: 置顶/免打扰等', 1, NOW(), NOW()),
('/im-business/api/file/**',          '文件上传下载',        'USER', 'SEC-22 RBAC', 1, NOW(), NOW()),
('/im-business/api/c2c/msg/**',       '单聊消息查询',        'USER', 'SEC-22 RBAC: 消息查询/搜索（归属校验见批 3b；datasource 精确规则 ADMIN 覆盖）', 1, NOW(), NOW()),
('/im-business/api/message/**',       '消息三族/转发/撤回',  'USER', 'SEC-22 RBAC: 转发/搜索/撤回/合并转发', 1, NOW(), NOW()),
('/im-business/api/msg/favorite/**',  '消息收藏',            'USER', 'SEC-22 RBAC', 1, NOW(), NOW()),
('/im-business/api/notification/**',  '通知设置',            'USER', 'SEC-22 RBAC', 1, NOW(), NOW()),
('/im-business/api/plaza/**',         '广场',                'USER', 'SEC-22 RBAC', 1, NOW(), NOW()),
('/im-business/api/push/**',          '推送',                'USER', 'SEC-22 RBAC', 1, NOW(), NOW()),
('/im-business/api/call/video/**',    '音视频通话',          'USER', 'SEC-22 RBAC', 1, NOW(), NOW()),
('/im-business/api/livekit/**',       'LiveKit 入房 Token',  'USER', 'SEC-22 RBAC（身份收敛见批 3b SEC-11）', 1, NOW(), NOW()),
('/im-business/api/user/**',          '用户信息',            'USER', 'SEC-22 RBAC: 搜索/批量信息/个人资料', 1, NOW(), NOW()),
('/im-social/health/**',              '健康模块',            'USER', 'SEC-22 RBAC: 用药/记录/SOS（归属校验见批 3b）', 1, NOW(), NOW()),
('/im-social/social/**',              '社交模块',            'USER', 'SEC-22 RBAC: 圈子/活动/动态/话题/问候/文件/发现', 1, NOW(), NOW()),
('/im-auth/api/device/**',            '设备管理（本人）',    'USER', 'SEC-22 RBAC: 设备列表/下线（身份经网关 X-User-Id，直连受 SEC-24 密钥保护）', 1, NOW(), NOW()),
('/im-auth/oauth/**',                 'OAuth 端点',          'USER', 'SEC-22 RBAC: token/refresh 为网关白名单不受此规则约束；logout/validate 兜底', 1, NOW(), NOW()),
('/im-auth/user/update',              '更新个人信息',        'USER', 'SEC-22 RBAC 精确规则', 1, NOW(), NOW()),
('/im-auth/user/change-password',     '修改密码',            'USER', 'SEC-22 RBAC 精确规则（凭据走 body 见批 4 SEC-16）', 1, NOW(), NOW());

-- ---------- PART 3: ADMIN 族（管理面，普通用户 -23 为正确 RBAC 行为） ----------
REPLACE INTO im_resource_role (resource_path, resource_name, roles, description, status, create_time, update_time) VALUES
('/im-auth/api/resource/**',             '资源权限管理',       'ADMIN', 'SEC-22 RBAC: 资源规则增删改查/刷新（8 端点）', 1, NOW(), NOW()),
('/im-auth/internal/test-data/**',       '压测数据入口',       'ADMIN', 'SEC-22 RBAC: /internal/test-data/users（另有三条件 fail-closed gate）', 1, NOW(), NOW()),
('/im-business/api/server-ack-simple/**','服务端 ACK 监控',    'ADMIN', 'SEC-22 RBAC: 2 端点', 1, NOW(), NOW()),
('/im-business/api/c2c/msg/datasource',  '数据源信息',         'ADMIN', 'SEC-22 RBAC: 精确规则优先于上方 USER 通配（批 3b 取舍：信息暴露面收敛）', 1, NOW(), NOW()),
('/im-auth/user/delete',                 '删除用户',           'ADMIN', 'SEC-22 RBAC: 危险操作仅管理员', 1, NOW(), NOW());

-- ---------- PART 4: 验证查询（执行后人工核对） ----------
-- 总条数与角色分布：
--   SELECT roles, COUNT(*) FROM im_resource_role WHERE status = 1 GROUP BY roles;
--   预期：ADMIN ≈ 157+5，USER = 21
-- 抽样核对精确规则存在：
--   SELECT resource_path, roles FROM im_resource_role
--    WHERE resource_path IN ('/im-business/api/c2c/msg/datasource', '/im-auth/user/delete', '/im-business/api/chat/**');
-- 缓存刷新（执行 SQL 后必须）：
--   curl -X POST http://<auth>/api/resource/refresh -H "Authorization: Bearer <ADMIN-JWT>"
--   或重启 im-auth（ResourceServiceImpl 启动全量加载）
