package com.xzll.business.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.xzll.business.entity.mysql.AssistantSocialPostReadonly;
import org.apache.ibatis.annotations.Mapper;

/** 朋友圈帖子只读 Mapper（business 跨模块只读 social_post，写路径归 im-social）。 */
@Mapper
public interface AssistantSocialPostReadonlyMapper extends BaseMapper<AssistantSocialPostReadonly> {
}
