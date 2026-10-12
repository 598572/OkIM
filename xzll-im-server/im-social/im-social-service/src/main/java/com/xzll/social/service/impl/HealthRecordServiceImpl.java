package com.xzll.social.service.impl;

import cn.hutool.json.JSONUtil;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.service.impl.ServiceImpl;
import com.xzll.social.entity.mysql.HealthRecord;
import com.xzll.social.mapper.HealthRecordMapper;
import com.xzll.social.service.HealthRecordService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026/4/1
 * @Description: 健康数据记录服务实现
 */
@Service
@Slf4j
public class HealthRecordServiceImpl extends ServiceImpl<HealthRecordMapper, HealthRecord> implements HealthRecordService {

    @Resource
    private HealthRecordMapper healthRecordMapper;

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean addRecord(HealthRecord record) {
        log.info("添加健康记录_入参: {}", JSONUtil.toJsonStr(record));
        try {
            record.setId(null);
            int result = healthRecordMapper.insert(record);
            log.info("添加健康记录_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("添加健康记录失败", e);
            return false;
        }
    }

    @Override
    public List<HealthRecord> getRecordList(Long userId, String recordType) {
        log.info("查询健康记录列表_userId: {}, recordType: {}", userId, recordType);
        try {
            LambdaQueryWrapper<HealthRecord> wrapper = Wrappers.lambdaQuery(HealthRecord.class)
                    .eq(HealthRecord::getUserId, userId)
                    .eq(StringUtils.hasText(recordType), HealthRecord::getRecordType, recordType)
                    .orderByDesc(HealthRecord::getRecordTime);
            return healthRecordMapper.selectList(wrapper);
        } catch (Exception e) {
            log.error("查询健康记录列表失败", e);
            return List.of();
        }
    }

    @Override
    public List<HealthRecord> getLatestRecords(Long userId) {
        log.info("查询最新健康记录_userId: {}", userId);
        try {
            LambdaQueryWrapper<HealthRecord> wrapper = Wrappers.lambdaQuery(HealthRecord.class)
                    .eq(HealthRecord::getUserId, userId)
                    .orderByDesc(HealthRecord::getRecordTime)
                    .last("LIMIT 20");
            return healthRecordMapper.selectList(wrapper);
        } catch (Exception e) {
            log.error("查询最新健康记录失败", e);
            return List.of();
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean deleteRecord(Long id, Long userId) {
        log.info("删除健康记录_id: {}, userId: {}", id, userId);
        try {
            LambdaQueryWrapper<HealthRecord> wrapper = Wrappers.lambdaQuery(HealthRecord.class)
                    .eq(HealthRecord::getId, id)
                    .eq(HealthRecord::getUserId, userId);
            int result = healthRecordMapper.delete(wrapper);
            log.info("删除健康记录_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("删除健康记录失败", e);
            return false;
        }
    }
}
