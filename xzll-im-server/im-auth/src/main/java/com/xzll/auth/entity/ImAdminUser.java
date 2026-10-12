package com.xzll.auth.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

/**
 * SEC-22: 管理员账号表实体——im_admin_user（user_id PK）。
 * loadUserByUsername 按此表判定用户是否为 ADMIN；不在表中即为普通 USER 角色。
 */
@Data
@TableName("im_admin_user")
public class ImAdminUser {

    /** 用户ID（主键，对应 im_user.user_id） */
    @TableId(value = "user_id", type = IdType.INPUT)
    private Long userId;
}
