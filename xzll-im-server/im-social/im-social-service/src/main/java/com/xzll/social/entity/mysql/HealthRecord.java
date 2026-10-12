package com.xzll.social.entity.mysql;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.math.BigDecimal;
import java.time.LocalDateTime;

/**
 * @Author: hzz
 * @Date: 2026-04-01
 * @Description: 健康数据记录表
 */
@Data
@TableName("health_record")
public class HealthRecord implements Serializable {

    private static final long serialVersionUID = 1L;

    @TableId(value = "id", type = IdType.AUTO)
    private Long id;

    private Long userId;

    private String recordType;

    private BigDecimal value;

    private String unit;

    private LocalDateTime recordTime;

    private String note;

    private LocalDateTime createdAt;
}
