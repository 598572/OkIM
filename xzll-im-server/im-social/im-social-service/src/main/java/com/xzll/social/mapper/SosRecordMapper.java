package com.xzll.social.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.xzll.social.entity.mysql.SosRecord;
import org.apache.ibatis.annotations.Mapper;

/**
 * @Author: hzz
 * @Date: 2026/4/1
 * @Description: SOS紧急呼叫记录Mapper
 */
@Mapper
public interface SosRecordMapper extends BaseMapper<SosRecord> {

}
