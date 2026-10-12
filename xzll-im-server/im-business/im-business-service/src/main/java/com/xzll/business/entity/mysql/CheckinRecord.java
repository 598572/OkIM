package com.xzll.business.entity.mysql;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDate;
import java.time.LocalDateTime;

/**
 * @Author: hzz
 * @Date: 2026-08-20
 * @Description: 打卡记录表实体类（ch7 一起打卡）
 */
@Data
@TableName("checkin_record")
public class CheckinRecord implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 主键
     */
    @TableId(value = "id", type = IdType.AUTO)
    private Long id;

    /**
     * 用户ID
     */
    private String userId;

    /**
     * 习惯标识：sleep-早睡 / fitness-健身 / reading-阅读
     */
    private String habitKey;

    /**
     * 打卡日期
     */
    private LocalDate checkinDate;

    /**
     * 创建时间
     */
    private LocalDateTime createdAt;
}
