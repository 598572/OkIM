package com.xzll.social.vo;

import com.xzll.social.entity.mysql.SocialComment;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * @Author: hzz
 * @Date: 2026-08-24
 * @Description: 评论响应VO（join 评论者昵称头像 + 回复楼层信息）
 */
@Data
public class CommentVO implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 主键
     */
    private Long id;

    /**
     * 帖子ID
     */
    private Long postId;

    /**
     * 评论用户业务ID（12位，im_user.user_id）
     */
    private String userId;

    /**
     * 父评论ID（NULL/空表示顶级评论）
     */
    private Long parentId;

    /**
     * 回复的目标用户业务ID（NULL/空表示非回复评论）
     */
    private Long replyToUserId;

    /**
     * 回复的目标用户昵称（join 取，非回复评论为 NULL）
     */
    private String replyToNickname;

    /**
     * 评论内容
     */
    private String content;

    /**
     * 点赞数
     */
    private Integer likeCount;

    /**
     * 创建时间
     */
    private LocalDateTime createdAt;

    /**
     * 评论者昵称（user_full_name 为空则取 user_name）
     */
    private String nickname;

    /**
     * 评论者头像URL
     */
    private String avatar;

    /**
     * 从实体拷贝基础字段
     */
    public static CommentVO from(SocialComment comment) {
        CommentVO vo = new CommentVO();
        vo.setId(comment.getId());
        vo.setPostId(comment.getPostId());
        vo.setUserId(comment.getUserId() != null ? String.valueOf(comment.getUserId()) : null);
        vo.setParentId(comment.getParentId());
        vo.setReplyToUserId(comment.getReplyToUserId());
        vo.setContent(comment.getContent());
        vo.setLikeCount(comment.getLikeCount());
        vo.setCreatedAt(comment.getCreatedAt());
        return vo;
    }
}
