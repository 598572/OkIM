package com.xzll.social.service;

import com.baomidou.mybatisplus.extension.service.IService;
import com.xzll.social.entity.mysql.HealthRecord;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026/4/1
 * @Description: 健康数据记录服务接口
 */
public interface HealthRecordService extends IService<HealthRecord> {

    boolean addRecord(HealthRecord record);

    List<HealthRecord> getRecordList(Long userId, String recordType);

    List<HealthRecord> getLatestRecords(Long userId);

    boolean deleteRecord(Long id, Long userId);
}
