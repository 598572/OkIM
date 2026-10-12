package com.xzll.business.entity.mysql;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * @Author: hzz
 * @Date: 2026-08-25
 * @Description: 群广场入群申请表（申请→群主审批）
 */
@Data
@TableName("im_group_join_request")
public class ImGroupJoinRequest implements Serializable {

    private static final long serialVersionUID = 1L;

    @TableId(type = IdType.AUTO)
    private Long id;

    /**
     * 申请ID（UUID）
     */
    private String requestId;

    /**
     * 目标群ID
     */
    private String groupId;

    /**
     * 申请人用户ID
     */
    private String userId;

    /**
     * 申请留言（可空）
     */
    private String message;

    /**
     * 状态：0-待审核，1-已同意，2-已拒绝
     */
    private Integer status;

    /**
     * 处理时间
     */
    private LocalDateTime handleTime;

    /**
     * 创建时间
     */
    private LocalDateTime createTime;

    /**
     * 更新时间
     */
    private LocalDateTime updateTime;

}
