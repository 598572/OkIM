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
 * @Description: SOS紧急呼叫记录表
 */
@Data
@TableName("sos_record")
public class SosRecord implements Serializable {

    private static final long serialVersionUID = 1L;

    @TableId(value = "id", type = IdType.AUTO)
    private Long id;

    private Long userId;

    private BigDecimal latitude;

    private BigDecimal longitude;

    private Long contactUserId;

    private String status;

    private LocalDateTime createdAt;
}
