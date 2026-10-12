package com.xzll.business.entity.mysql;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * 音视频通话成员实体
 */
@Data
@TableName("video_call_member")
public class VideoCallMember implements Serializable {

    private static final long serialVersionUID = 1L;

    @TableId(type = IdType.AUTO)
    private Long id;

    /** 通话ID */
    private String callId;

    /** 用户ID */
    private String userId;

    /** 角色：1-呼叫人，2-被呼叫人 */
    private Integer role;

    /** 状态：0-待接听，1-已接听(在线)，2-已拒绝，3-已离开 */
    private Integer status;

    /** 个人拒绝原因：1-手动拒接，2-忙线（与 session 级 reason 区分） */
    private Integer reason;

    /** 加入时间 */
    private LocalDateTime joinTime;

    /** 离开时间 */
    private LocalDateTime leaveTime;

    private LocalDateTime createTime;
}
