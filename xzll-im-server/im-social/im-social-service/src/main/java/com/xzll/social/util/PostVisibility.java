package com.xzll.social.util;

import com.xzll.social.entity.mysql.SocialPost;

import java.util.Set;

/**
 * 朋友圈可见性纯函数。
 *
 * 规则：公开动态（visibility=1）任何登录用户可见；
 * 仅自己可见（visibility=2）仅作者本人可见；
 * 其余动态仅作者本人与作者好友可见；
 * visibility 为 null（老数据/未传）按默认「仅好友可见」处理。
 */
public final class PostVisibility {

    /** 可见性：仅好友可见（默认） */
    public static final int FRIENDS_ONLY = 0;

    /** 可见性：公开 */
    public static final int PUBLIC = 1;

    /** 可见性：仅自己可见（仅作者本人可见） */
    public static final int PRIVATE = 2;

    private PostVisibility() {
    }

    /**
     * 判断动态对查看者是否可见。
     *
     * 规则：公开动态（visibility=1）任何登录用户可见；
     * 仅自己可见（visibility=2）仅作者本人可见（好友/陌生人都不可见）；
     * 其余动态（visibility=0/缺失）仅作者本人与作者好友可见。
     *
     * @param post      动态（可为 null）
     * @param viewerId  查看者用户ID（可为 null）
     * @param friendIds 查看者的好友ID集合（可为 null，视为无好友）
     * @return 可见返回 true
     */
    public static boolean isVisibleTo(SocialPost post, String viewerId, Set<String> friendIds) {
        if (post == null || viewerId == null) {
            return false;
        }
        int visibility = post.getVisibility() == null ? FRIENDS_ONLY : post.getVisibility();
        String authorId = post.getUserId() == null ? null : String.valueOf(post.getUserId());
        // 仅自己可见：仅作者本人可见
        if (visibility == PRIVATE) {
            return viewerId.equals(authorId);
        }
        // 公开动态任何登录用户可见
        if (visibility == PUBLIC) {
            return true;
        }
        // 作者本人永远可见
        if (viewerId.equals(authorId)) {
            return true;
        }
        // 作者好友可见
        return authorId != null && friendIds != null && friendIds.contains(authorId);
    }

    /**
     * 是否为「仅自己可见」动态（用于热门/推荐等聚合路径排除）。
     */
    public static boolean isPrivate(SocialPost post) {
        return post != null && post.getVisibility() != null && post.getVisibility() == PRIVATE;
    }
}
