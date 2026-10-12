package com.xzll.business.entity.mysql;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * 音视频通话会话实体
 */
@Data
@TableName("video_call_session")
public class VideoCallSession implements Serializable {

    private static final long serialVersionUID = 1L;

    @TableId(type = IdType.AUTO)
    private Long id;

    /** 通话ID（唯一标识） */
    private String callId;

    /** 呼叫人ID */
    private String callerId;

    /** 被呼叫人ID（群通话无单一被叫，可为空） */
    private String calleeId;

    /** 群组 ID（群通话时填，c2c 时为空） */
    private String groupId;

    /** LiveKit房间名 */
    private String roomName;

    /** 媒体类型：1-视频，2-语音 */
    private Integer mediaType;

    /** 通话场景：1-c2c 单聊，2-group 群聊 */
    private Integer scene;

    /** 状态：0-呼叫中，1-通话中，2-已结束，3-无人接听，4-已拒绝 */
    private Integer status;

    /** 开始时间 */
    private LocalDateTime startTime;

    /** 结束时间 */
    private LocalDateTime endTime;

    /** 通话时长（秒） */
    private Integer duration;

    private LocalDateTime createTime;

    private LocalDateTime updateTime;
}
