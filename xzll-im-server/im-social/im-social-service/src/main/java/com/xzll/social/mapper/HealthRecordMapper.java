package com.xzll.social.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.xzll.social.entity.mysql.HealthRecord;
import org.apache.ibatis.annotations.Mapper;

/**
 * @Author: hzz
 * @Date: 2026/4/1
 * @Description: 健康数据记录Mapper
 */
@Mapper
public interface HealthRecordMapper extends BaseMapper<HealthRecord> {

}
