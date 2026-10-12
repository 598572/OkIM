package com.xzll.auth.mapper;

import com.xzll.auth.entity.ImAdminUser;
import org.apache.ibatis.annotations.Mapper;

/**
 * SEC-22: 管理员账号 mapper——查 im_admin_user 判定 ADMIN 身份。
 */
@Mapper
public interface ImAdminUserMapper extends com.baomidou.mybatisplus.core.mapper.BaseMapper<ImAdminUser> {
}
