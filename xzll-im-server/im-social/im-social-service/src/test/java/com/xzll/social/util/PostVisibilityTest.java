package com.xzll.social.util;

import com.xzll.social.entity.mysql.SocialPost;
import org.junit.jupiter.api.Test;

import java.util.Set;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * 朋友圈可见性纯函数单测：本人可见 / 好友可见 / 陌生人不可见 / 公开可见。
 */
class PostVisibilityTest {

    private SocialPost post(long id, Long authorId, Integer visibility) {
        SocialPost post = new SocialPost();
        post.setId(id);
        post.setUserId(authorId);
        post.setVisibility(visibility);
        return post;
    }

    @Test
    void selfAlwaysVisible() {
        assertTrue(PostVisibility.isVisibleTo(post(1L, 100L, PostVisibility.FRIENDS_ONLY), "100", Set.of()));
    }

    @Test
    void friendVisible() {
        assertTrue(PostVisibility.isVisibleTo(post(1L, 200L, PostVisibility.FRIENDS_ONLY), "100", Set.of("200")));
    }

    @Test
    void strangerNotVisible() {
        assertFalse(PostVisibility.isVisibleTo(post(1L, 999L, PostVisibility.FRIENDS_ONLY), "100", Set.of("200")));
    }

    @Test
    void publicPostVisibleToStranger() {
        assertTrue(PostVisibility.isVisibleTo(post(1L, 999L, PostVisibility.PUBLIC), "100", Set.of()));
    }

    @Test
    void selfSeesOwnPrivatePost() {
        // 仅自己可见（visibility=2）：作者本人可见
        assertTrue(PostVisibility.isVisibleTo(post(1L, 100L, PostVisibility.PRIVATE), "100", Set.of()));
    }

    @Test
    void friendCannotSeeFriendsPrivatePost() {
        // 仅自己可见=仅作者本人可见，好友也不行
        assertFalse(PostVisibility.isVisibleTo(post(1L, 200L, PostVisibility.PRIVATE), "100", Set.of("200")));
    }

    @Test
    void strangerCannotSeePrivatePost() {
        assertFalse(PostVisibility.isVisibleTo(post(1L, 999L, PostVisibility.PRIVATE), "100", Set.of()));
    }

    @Test
    void nullVisibilityMeansFriendsOnly() {
        // 老数据/未传 visibility 的帖子按默认「仅好友可见」处理
        assertFalse(PostVisibility.isVisibleTo(post(1L, 999L, null), "100", Set.of("200")));
        assertTrue(PostVisibility.isVisibleTo(post(1L, 100L, null), "100", Set.of()));
    }

    @Test
    void nullPostNotVisible() {
        assertFalse(PostVisibility.isVisibleTo(null, "100", Set.of("200")));
    }

    @Test
    void nullViewerNotVisible() {
        assertFalse(PostVisibility.isVisibleTo(post(1L, 100L, PostVisibility.FRIENDS_ONLY), null, Set.of()));
    }

    @Test
    void nullFriendIdsNotVisibleToStranger() {
        assertFalse(PostVisibility.isVisibleTo(post(1L, 999L, PostVisibility.FRIENDS_ONLY), "100", null));
    }

    @Test
    void nullAuthorNotVisibleToStranger() {
        assertFalse(PostVisibility.isVisibleTo(post(1L, null, PostVisibility.FRIENDS_ONLY), "100", Set.of()));
    }
}
