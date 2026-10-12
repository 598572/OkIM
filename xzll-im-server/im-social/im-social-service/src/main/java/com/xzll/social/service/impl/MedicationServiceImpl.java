package com.xzll.social.service.impl;

import cn.hutool.json.JSONUtil;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.service.impl.ServiceImpl;
import com.xzll.social.entity.mysql.HealthMedication;
import com.xzll.social.mapper.HealthMedicationMapper;
import com.xzll.social.service.MedicationService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026/4/1
 * @Description: 用药管理服务实现
 */
@Service
@Slf4j
public class MedicationServiceImpl extends ServiceImpl<HealthMedicationMapper, HealthMedication> implements MedicationService {

    @Resource
    private HealthMedicationMapper healthMedicationMapper;

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean addMedication(HealthMedication medication) {
        log.info("添加用药记录_入参: {}", JSONUtil.toJsonStr(medication));
        try {
            medication.setId(null);
            int result = healthMedicationMapper.insert(medication);
            log.info("添加用药记录_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("添加用药记录失败", e);
            return false;
        }
    }

    @Override
    public List<HealthMedication> getMedicationList(Long userId) {
        log.info("查询用药列表_userId: {}", userId);
        try {
            LambdaQueryWrapper<HealthMedication> wrapper = Wrappers.lambdaQuery(HealthMedication.class)
                    .eq(HealthMedication::getUserId, userId)
                    .orderByDesc(HealthMedication::getCreatedAt);
            return healthMedicationMapper.selectList(wrapper);
        } catch (Exception e) {
            log.error("查询用药列表失败", e);
            return List.of();
        }
    }

    @Override
    public HealthMedication getMedicationById(Long id) {
        log.info("查询用药详情_id: {}", id);
        try {
            return healthMedicationMapper.selectById(id);
        } catch (Exception e) {
            log.error("查询用药详情失败", e);
            return null;
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean updateMedication(HealthMedication medication) {
        log.info("更新用药记录_入参: {}", JSONUtil.toJsonStr(medication));
        try {
            int result = healthMedicationMapper.updateById(medication);
            log.info("更新用药记录_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("更新用药记录失败", e);
            return false;
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean deleteMedication(Long id, Long userId) {
        log.info("删除用药记录_id: {}, userId: {}", id, userId);
        try {
            LambdaQueryWrapper<HealthMedication> wrapper = Wrappers.lambdaQuery(HealthMedication.class)
                    .eq(HealthMedication::getId, id)
                    .eq(HealthMedication::getUserId, userId);
            int result = healthMedicationMapper.delete(wrapper);
            log.info("删除用药记录_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("删除用药记录失败", e);
            return false;
        }
    }
}
