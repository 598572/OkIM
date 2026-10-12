package com.xzll.social.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.xzll.common.pojo.entity.ImUserDO;
import org.apache.ibatis.annotations.Mapper;

/**
 * @Author: hzz
 * @Date: 2026-08-24
 * @Description: im_user 用户表 Mapper（附近的人列表补昵称头像）
 */
@Mapper
public interface ImUserMapper extends BaseMapper<ImUserDO> {

}
