package com.xzll.social.service;

import com.baomidou.mybatisplus.extension.service.IService;
import com.xzll.social.entity.mysql.HealthMedication;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026/4/1
 * @Description: 用药管理服务接口
 */
public interface MedicationService extends IService<HealthMedication> {

    boolean addMedication(HealthMedication medication);

    List<HealthMedication> getMedicationList(Long userId);

    HealthMedication getMedicationById(Long id);

    boolean updateMedication(HealthMedication medication);

    boolean deleteMedication(Long id, Long userId);
}
