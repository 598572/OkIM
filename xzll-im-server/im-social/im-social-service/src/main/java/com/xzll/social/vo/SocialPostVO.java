package com.xzll.social.vo;

import com.xzll.social.entity.mysql.SocialPost;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;
import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026-08-24
 * @Description: 动态列表/详情响应VO（join 用户昵称头像）
 */
@Data
public class SocialPostVO implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 主键
     */
    private Long id;

    /**
     * 发帖用户业务ID（12位，im_user.user_id）
     */
    private String userId;

    /**
     * 圈子ID
     */
    private Long circleId;

    /**
     * 帖子内容
     */
    private String content;

    /**
     * 媒体资源URL（JSON格式）
     */
    private String mediaUrls;

    /**
     * 语音URL
     */
    private String voiceUrl;

    /**
     * 语音时长（秒）
     */
    private Integer voiceDuration;

    /**
     * 帖子类型：1-图文，2-视频，3-语音
     */
    private Integer postType;

    /**
     * 可见性：0-仅好友可见（默认），1-公开，2-仅自己可见
     */
    private Integer visibility;

    /**
     * 点赞数
     */
    private Integer likeCount;

    /**
     * 评论数
     */
    private Integer commentCount;

    /**
     * 分享数
     */
    private Integer shareCount;

    /**
     * 状态：1-正常，2-隐藏，3-删除
     */
    private Integer status;

    /**
     * 创建时间
     */
    private LocalDateTime createdAt;

    /**
     * 更新时间
     */
    private LocalDateTime updatedAt;

    /**
     * 发帖人昵称（user_full_name 为空则取 user_name）
     */
    private String nickname;

    /**
     * 发帖人头像URL
     */
    private String avatar;

    /**
     * 点赞人昵称列表（按点赞时间正序，最多前 10 个，微信 feed 直显「赞」墙）
     */
    private List<String> likeUsers;

    /**
     * 评论摘要（最近 3 条，微信 feed 直显评论区）
     */
    private List<CommentVO> comments;

    /**
     * 从实体拷贝基础字段
     */
    public static SocialPostVO from(SocialPost post) {
        SocialPostVO vo = new SocialPostVO();
        vo.setId(post.getId());
        vo.setUserId(post.getUserId() != null ? String.valueOf(post.getUserId()) : null);
        vo.setCircleId(post.getCircleId());
        vo.setContent(post.getContent());
        vo.setMediaUrls(post.getMediaUrls());
        vo.setVoiceUrl(post.getVoiceUrl());
        vo.setVoiceDuration(post.getVoiceDuration());
        vo.setPostType(post.getPostType());
        vo.setVisibility(post.getVisibility());
        vo.setLikeCount(post.getLikeCount());
        vo.setCommentCount(post.getCommentCount());
        vo.setShareCount(post.getShareCount());
        vo.setStatus(post.getStatus());
        vo.setCreatedAt(post.getCreatedAt());
        vo.setUpdatedAt(post.getUpdatedAt());
        return vo;
    }
}
