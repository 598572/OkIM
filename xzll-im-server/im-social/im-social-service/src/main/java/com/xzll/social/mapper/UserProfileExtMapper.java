package com.xzll.social.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.xzll.social.entity.mysql.UserProfileExt;
import org.apache.ibatis.annotations.Mapper;

/**
 * @Author: hzz
 * @Date: 2026/3/28
 * @Description: 用户扩展信息Mapper
 */
@Mapper
public interface UserProfileExtMapper extends BaseMapper<UserProfileExt> {

}
