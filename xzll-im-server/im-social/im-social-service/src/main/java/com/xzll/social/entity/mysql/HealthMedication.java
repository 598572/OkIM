package com.xzll.social.entity.mysql;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDate;
import java.time.LocalDateTime;

/**
 * @Author: hzz
 * @Date: 2026-04-01
 * @Description: 用药记录表
 */
@Data
@TableName("health_medication")
public class HealthMedication implements Serializable {

    private static final long serialVersionUID = 1L;

    @TableId(value = "id", type = IdType.AUTO)
    private Long id;

    private Long userId;

    private String medicineName;

    private String dosage;

    private String frequency;

    private String timePoints;

    private LocalDate startDate;

    private LocalDate endDate;

    private Integer status;

    private LocalDateTime createdAt;

    private LocalDateTime updatedAt;
}
