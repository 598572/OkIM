package com.xzll.auth.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

/**
 * 书稿 9.3.3: 企业管理员账号表实体——im_enterprise_admin（user_id PK）。
 * 与 im_admin_user 同构的提升白名单：在表中 => 登录签发追加 ENTERPRISE_ADMIN 角色
 * （企业成员管理接口 /api/enterprise/** 专属），不在表中不影响既有角色。
 */
@Data
@TableName("im_enterprise_admin")
public class ImEnterpriseAdmin {

    /** 用户ID（主键，对应 im_user.user_id） */
    @TableId(value = "user_id", type = IdType.INPUT)
    private Long userId;
}
