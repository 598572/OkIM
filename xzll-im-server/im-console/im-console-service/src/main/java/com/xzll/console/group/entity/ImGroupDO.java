package com.xzll.console.group.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.util.Date;

/**
 * @Author: hzz
 * @Date: 2026/08/31
 * @Description: 群组信息实体类（管理后台直查共享存储）
 */
@Data
@TableName("im_group")
public class ImGroupDO implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 主键
     */
    @TableId(value = "id", type = IdType.AUTO)
    private Long id;

    /**
     * 群组ID（雪花算法）
     */
    private String groupId;

    /**
     * 群名称
     */
    private String groupName;

    /**
     * 群头像
     */
    private String groupAvatar;

    /**
     * 群描述
     */
    private String groupDesc;

    /**
     * 群公告
     */
    private String notice;

    /**
     * 群主ID
     */
    private String ownerId;

    /**
     * 最大成员数
     */
    private Integer maxMemberCount;

    /**
     * 当前成员数（冗余计数）
     */
    private Integer currentCount;

    /**
     * 群类型：1-普通群，2-企业群
     */
    private Integer groupType;

    /**
     * 全员禁言：0-关闭，1-开启
     */
    private Integer allMuted;

    /**
     * 状态：1-正常，2-已解散
     */
    private Integer status;

    /**
     * 创建时间
     */
    private Date createTime;

    /**
     * 更新时间
     */
    private Date updateTime;
}
