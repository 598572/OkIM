package com.xzll.social.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.xzll.social.entity.mysql.SocialLike;
import org.apache.ibatis.annotations.Mapper;

/**
 * @Author: hzz
 * @Date: 2026/3/28
 * @Description: 点赞Mapper
 */
@Mapper
public interface SocialLikeMapper extends BaseMapper<SocialLike> {

}
