package com.xzll.social.service;

import com.baomidou.mybatisplus.extension.service.IService;
import com.xzll.social.entity.mysql.SosRecord;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026/4/1
 * @Description: SOS紧急呼叫服务接口
 */
public interface SosService extends IService<SosRecord> {

    Long createSos(SosRecord sosRecord);

    boolean updateSosStatus(Long id, String status);

    List<SosRecord> getSosHistory(Long userId);
}
