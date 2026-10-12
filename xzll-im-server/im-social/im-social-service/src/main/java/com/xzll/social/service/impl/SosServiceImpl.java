package com.xzll.social.service.impl;

import cn.hutool.json.JSONUtil;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.service.impl.ServiceImpl;
import com.xzll.social.entity.mysql.SosRecord;
import com.xzll.social.mapper.SosRecordMapper;
import com.xzll.social.service.SosService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026/4/1
 * @Description: SOS紧急呼叫服务实现
 */
@Service
@Slf4j
public class SosServiceImpl extends ServiceImpl<SosRecordMapper, SosRecord> implements SosService {

    @Resource
    private SosRecordMapper sosRecordMapper;

    @Override
    @Transactional(rollbackFor = Exception.class)
    public Long createSos(SosRecord sosRecord) {
        log.info("创建SOS紧急呼叫_入参: {}", JSONUtil.toJsonStr(sosRecord));
        try {
            sosRecord.setId(null);
            sosRecord.setStatus("calling");
            int result = sosRecordMapper.insert(sosRecord);
            if (result > 0) {
                log.info("创建SOS紧急呼叫_成功, id: {}", sosRecord.getId());
                return sosRecord.getId();
            }
            log.info("创建SOS紧急呼叫_失败");
            return null;
        } catch (Exception e) {
            log.error("创建SOS紧急呼叫失败", e);
            return null;
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean updateSosStatus(Long id, String status) {
        log.info("更新SOS状态_id: {}, status: {}", id, status);
        try {
            SosRecord record = new SosRecord();
            record.setId(id);
            record.setStatus(status);
            int result = sosRecordMapper.updateById(record);
            log.info("更新SOS状态_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("更新SOS状态失败", e);
            return false;
        }
    }

    @Override
    public List<SosRecord> getSosHistory(Long userId) {
        log.info("查询SOS历史记录_userId: {}", userId);
        try {
            LambdaQueryWrapper<SosRecord> wrapper = Wrappers.lambdaQuery(SosRecord.class)
                    .eq(SosRecord::getUserId, userId)
                    .orderByDesc(SosRecord::getCreatedAt);
            return sosRecordMapper.selectList(wrapper);
        } catch (Exception e) {
            log.error("查询SOS历史记录失败", e);
            return List.of();
        }
    }
}
