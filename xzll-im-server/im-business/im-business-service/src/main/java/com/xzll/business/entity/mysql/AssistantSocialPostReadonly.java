package com.xzll.business.entity.mysql;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * 朋友圈帖子只读映射（round-7 助手 get_my_moments 工具用）。
 * 表归属 im-social 服务写入；business 仅做本人数据的只读查询，
 * 不写此表（写路径归 im-social PostService）。
 */
@Data
@TableName("social_post")
public class AssistantSocialPostReadonly implements Serializable {

    private static final long serialVersionUID = 1L;

    @TableId(type = IdType.AUTO)
    private Long id;

    private Long userId;

    private String content;

    private String mediaUrls;

    private Integer likeCount;

    private Integer commentCount;

    /** 1=正常（其余为删除/隐藏态，不进入助手查询） */
    private Integer status;

    private LocalDateTime createdAt;
}
