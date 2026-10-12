package com.xzll.social.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.xzll.social.entity.mysql.SocialComment;
import org.apache.ibatis.annotations.Mapper;

/**
 * @Author: hzz
 * @Date: 2026/3/28
 * @Description: 评论Mapper
 */
@Mapper
public interface SocialCommentMapper extends BaseMapper<SocialComment> {

}
