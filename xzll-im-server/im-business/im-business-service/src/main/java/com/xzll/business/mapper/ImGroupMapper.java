package com.xzll.business.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.xzll.business.entity.mysql.ImGroup;
import org.apache.ibatis.annotations.Mapper;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Update;

/**
 * @Author: hzz
 * @Date: 2026-02-05
 * @Description: 群组信息表 Mapper
 */
@Mapper
public interface ImGroupMapper extends BaseMapper<ImGroup> {

    @Update("UPDATE im_group SET current_count = current_count + #{delta}, update_time = NOW() WHERE group_id = #{groupId} AND status = 1")
    int incrementCurrentCount(@Param("groupId") String groupId, @Param("delta") int delta);
}
