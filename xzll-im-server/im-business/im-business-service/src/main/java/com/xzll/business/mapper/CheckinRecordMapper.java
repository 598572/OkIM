package com.xzll.business.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.xzll.business.entity.mysql.CheckinRecord;
import org.apache.ibatis.annotations.Mapper;

/**
 * @Author: hzz
 * @Date: 2026-08-20
 * @Description: 打卡记录表 Mapper
 */
@Mapper
public interface CheckinRecordMapper extends BaseMapper<CheckinRecord> {
}
