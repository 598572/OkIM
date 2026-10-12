package com.xzll.business.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.xzll.business.entity.mysql.AssistantTask;
import org.apache.ibatis.annotations.Mapper;

/**
 * IM消息助手任务 Mapper（MyBatis-Plus，与既有 Mapper 同范式）。
 */
@Mapper
public interface AssistantTaskMapper extends BaseMapper<AssistantTask> {
}
