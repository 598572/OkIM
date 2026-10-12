package com.xzll.console.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.xzll.console.entity.SocialTopicDO;
import org.apache.ibatis.annotations.Mapper;

/**
 * 社交话题Mapper（直查 im-social 共享表 social_topic）
 *
 * @author xzll
 */
@Mapper
public interface SocialTopicMapper extends BaseMapper<SocialTopicDO> {
}
