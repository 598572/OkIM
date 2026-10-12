-- v71(2026-09-15): 登录查询索引修复——im_user.user_name 无索引导致每次登录全表扫描
-- 11 万行（214-286ms/次），随用户数线性恶化；压测 10 万连接爬坡被钉死在 ~50/s。
-- 修复后：const 索引命中 0.6ms。若重建 im_user 表，必须保留本索引。
USE xzll_im_db_0;
ALTER TABLE im_user ADD UNIQUE INDEX uk_user_name (user_name);
