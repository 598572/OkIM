package com.xzll.social.service.impl;

import com.baomidou.mybatisplus.core.MybatisConfiguration;
import com.baomidou.mybatisplus.core.conditions.Wrapper;
import com.baomidou.mybatisplus.core.metadata.TableInfoHelper;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.xzll.common.constant.answercode.AnswerCode;
import com.xzll.common.exception.XzllBusinessException;
import com.xzll.common.pojo.entity.ImUserDO;
import com.xzll.social.entity.mysql.SocialComment;
import com.xzll.social.entity.mysql.SocialLike;
import com.xzll.social.entity.mysql.SocialPost;
import com.xzll.social.mapper.ImUserMapper;
import com.xzll.social.mapper.SocialCommentMapper;
import com.xzll.social.mapper.SocialLikeMapper;
import com.xzll.social.mapper.SocialPostMapper;
import com.xzll.social.service.FriendQueryService;
import com.xzll.social.service.SocialCacheService;
import com.xzll.social.vo.CommentVO;
import com.xzll.social.vo.SocialLikeVO;
import com.xzll.social.vo.SocialPostVO;
import org.apache.ibatis.builder.MapperBuilderAssistant;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.time.LocalDateTime;
import java.util.List;
import java.util.Set;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 朋友圈服务层单测：
 * 好友可见性过滤（FriendQueryService 用 mock）+ 昵称头像 join + 点赞写穿 + 评论楼层。
 */
@ExtendWith(MockitoExtension.class)
class PostServiceImplTest {

    @Mock
    private SocialPostMapper socialPostMapper;

    @Mock
    private SocialCommentMapper socialCommentMapper;

    @Mock
    private SocialLikeMapper socialLikeMapper;

    @Mock
    private ImUserMapper imUserMapper;

    @Mock
    private SocialCacheService socialCacheService;

    @Mock
    private FriendQueryService friendQueryService;

    @InjectMocks
    private PostServiceImpl postServiceImpl;

    @BeforeAll
    static void initMybatisPlusTableInfo() {
        // 无 Spring 上下文下初始化实体元数据，供 LambdaQueryWrapper 解析列名
        TableInfoHelper.initTableInfo(new MapperBuilderAssistant(new MybatisConfiguration(), ""), SocialPost.class);
        TableInfoHelper.initTableInfo(new MapperBuilderAssistant(new MybatisConfiguration(), ""), SocialComment.class);
        TableInfoHelper.initTableInfo(new MapperBuilderAssistant(new MybatisConfiguration(), ""), ImUserDO.class);
    }

    private SocialPost post(Long id, Long authorId, Integer visibility) {
        SocialPost p = new SocialPost();
        p.setId(id);
        p.setUserId(authorId);
        p.setVisibility(visibility);
        p.setStatus(1);
        p.setLikeCount(0);
        p.setCommentCount(0);
        p.setCreatedAt(LocalDateTime.now());
        return p;
    }

    private ImUserDO user(Long id, String bizId, String fullName, String name) {
        ImUserDO u = new ImUserDO();
        u.setId(id);
        u.setUserId(bizId);
        u.setUserFullName(fullName);
        u.setUserName(name);
        u.setHeadImage("/avatar/" + bizId + ".png");
        return u;
    }

    // ==================== 列表过滤 ====================

    @Test
    void getPostListFiltersStrangerKeepsFriendAndPublic() {
        SocialPost own = post(1L, 100L, 0);
        SocialPost friendPost = post(2L, 200L, 0);
        SocialPost stranger = post(3L, 999L, 0);
        SocialPost publicPost = post(4L, 998L, 1);

        Page<SocialPost> page = new Page<>(1, 20);
        page.setRecords(List.of(own, friendPost, stranger, publicPost));

        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));
        when(socialPostMapper.selectPage(any(), any())).thenReturn(page);

        List<SocialPostVO> result = postServiceImpl.getPostList("100", 1, 20);

        assertEquals(3, result.size());
        assertTrue(result.stream().anyMatch(p -> p.getId() == 1L));
        assertTrue(result.stream().anyMatch(p -> p.getId() == 2L));
        assertTrue(result.stream().anyMatch(p -> p.getId() == 4L));
        assertFalse(result.stream().anyMatch(p -> p.getId() == 3L));
    }

    @Test
    void getPostListDegradesToOwnOnlyWhenFriendQueryFails() {
        // FriendQueryService 内部 fail-closed 返回空集合 → 仅本人动态可见
        SocialPost own = post(1L, 100L, 0);
        SocialPost stranger = post(3L, 999L, 0);

        Page<SocialPost> page = new Page<>(1, 20);
        page.setRecords(List.of(own, stranger));

        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of());
        when(socialPostMapper.selectPage(any(), any())).thenReturn(page);

        List<SocialPostVO> result = postServiceImpl.getPostList("100", 1, 20);

        assertEquals(1, result.size());
        assertEquals(1L, result.get(0).getId());
    }

    // ==================== 昵称头像 join ====================

    @Test
    void getPostListEnrichesNicknameAvatarAndBusinessUserId() {
        SocialPost own = post(1L, 100L, 0);
        SocialPost publicPost = post(2L, 200L, 1);

        Page<SocialPost> page = new Page<>(1, 20);
        page.setRecords(List.of(own, publicPost));

        ImUserDO author = user(68L, "100", "阿航", "hang");
        ImUserDO publicAuthor = user(69L, "200", "", "pub"); // user_full_name 为空 → 回退 user_name

        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));
        when(socialPostMapper.selectPage(any(), any())).thenReturn(page);
        when(imUserMapper.selectList(any())).thenReturn(List.of(author, publicAuthor));

        List<SocialPostVO> result = postServiceImpl.getPostList("100", 1, 20);

        assertEquals(2, result.size());
        SocialPostVO vo1 = result.get(0);
        assertEquals("100", vo1.getUserId());
        assertEquals("阿航", vo1.getNickname());
        assertEquals("/avatar/100.png", vo1.getAvatar());
        SocialPostVO vo2 = result.get(1);
        assertEquals("200", vo2.getUserId());
        assertEquals("pub", vo2.getNickname());
        assertEquals("/avatar/200.png", vo2.getAvatar());
    }

    @Test
    void getPostListBatchQueriesUsersOnce() {
        // 列表多帖只发一次 im_user 查询（无 N+1）
        SocialPost p1 = post(1L, 100L, 0);
        SocialPost p2 = post(2L, 200L, 0);

        Page<SocialPost> page = new Page<>(1, 20);
        page.setRecords(List.of(p1, p2));

        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));
        when(socialPostMapper.selectPage(any(), any())).thenReturn(page);
        when(imUserMapper.selectList(any())).thenReturn(List.of());

        postServiceImpl.getPostList("100", 1, 20);

        verify(imUserMapper, times(1)).selectList(any());
    }

    // ==================== 详情校验 ====================

    @Test
    void getPostByIdDeniesStranger() {
        SocialPost stranger = post(3L, 999L, 0);
        when(socialCacheService.getCachedPost("3")).thenReturn(null);
        when(socialPostMapper.selectById(3L)).thenReturn(stranger);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));

        XzllBusinessException e = assertThrows(XzllBusinessException.class,
                () -> postServiceImpl.getPostById("3", "100"));
        assertEquals(AnswerCode.FORBIDDEN.getCode(), e.getCode());
    }

    @Test
    void getPostByIdAllowsFriendAndEnrichesNickname() {
        SocialPost friendPost = post(2L, 200L, 0);
        ImUserDO author = user(69L, "200", "阿航", "hang");
        when(socialCacheService.getCachedPost("2")).thenReturn(null);
        when(socialPostMapper.selectById(2L)).thenReturn(friendPost);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));
        when(imUserMapper.selectList(any())).thenReturn(List.of(author));

        SocialPostVO result = postServiceImpl.getPostById("2", "100");
        assertNotNull(result);
        assertEquals(2L, result.getId());
        assertEquals("200", result.getUserId());
        assertEquals("阿航", result.getNickname());
        assertEquals("/avatar/200.png", result.getAvatar());
    }

    // ==================== 点赞校验 ====================

    @Test
    void toggleLikeDeniesStranger() {
        SocialPost stranger = post(3L, 999L, 0);
        when(socialCacheService.getCachedPost("3")).thenReturn(null);
        when(socialPostMapper.selectById(3L)).thenReturn(stranger);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));

        assertThrows(XzllBusinessException.class, () -> postServiceImpl.toggleLike("3", "100"));
        verify(socialCacheService, never()).isLiked(any(), any());
    }

    @Test
    void toggleLikeAllowsFriend() {
        SocialPost friendPost = post(2L, 200L, 0);
        when(socialCacheService.getCachedPost("2")).thenReturn(null);
        when(socialPostMapper.selectById(2L)).thenReturn(friendPost);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));
        when(socialCacheService.isLiked("2", "100")).thenReturn(false);

        assertTrue(postServiceImpl.toggleLike("2", "100"));
        verify(socialCacheService, times(1)).like("2", "100");
    }

    // ==================== 点赞写穿 MySQL（点赞列表数据源） ====================

    @Test
    void toggleLikeWritesThroughToDB() {
        SocialPost friendPost = post(2L, 200L, 0);
        when(socialCacheService.getCachedPost("2")).thenReturn(null);
        when(socialPostMapper.selectById(2L)).thenReturn(friendPost);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));
        when(socialCacheService.isLiked("2", "100")).thenReturn(false);
        when(socialCacheService.getLikeCount("2")).thenReturn(1L);

        assertTrue(postServiceImpl.toggleLike("2", "100"));

        verify(socialLikeMapper, times(1)).insert(any());
    }

    @Test
    void toggleUnlikeRemovesLikeFromDB() {
        SocialPost friendPost = post(2L, 200L, 0);
        when(socialCacheService.getCachedPost("2")).thenReturn(null);
        when(socialPostMapper.selectById(2L)).thenReturn(friendPost);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));
        when(socialCacheService.isLiked("2", "100")).thenReturn(true);
        when(socialCacheService.getLikeCount("2")).thenReturn(0L);

        assertTrue(postServiceImpl.toggleLike("2", "100"));

        verify(socialLikeMapper, times(1)).delete(any());
    }

    // ==================== 评论校验 ====================

    @Test
    void addCommentDeniesStranger() {
        SocialPost stranger = post(3L, 999L, 0);
        when(socialCacheService.getCachedPost("3")).thenReturn(null);
        when(socialPostMapper.selectById(3L)).thenReturn(stranger);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));

        assertThrows(XzllBusinessException.class,
                () -> postServiceImpl.addComment("3", "100", "hi", null, null));
        verify(socialCommentMapper, never()).insert(any());
    }

    @Test
    void addCommentAllowsFriend() {
        SocialPost friendPost = post(2L, 200L, 0);
        when(socialCacheService.getCachedPost("2")).thenReturn(null);
        when(socialPostMapper.selectById(2L)).thenReturn(friendPost);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));
        when(socialCommentMapper.insert(any())).thenReturn(1);

        assertTrue(postServiceImpl.addComment("2", "100", "hi", null, null));
        verify(socialCommentMapper, times(1)).insert(any());
    }

    @Test
    void addCommentPersistsParentIdAndReplyToUserId() {
        SocialPost friendPost = post(2L, 200L, 0);
        when(socialCacheService.getCachedPost("2")).thenReturn(null);
        when(socialPostMapper.selectById(2L)).thenReturn(friendPost);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));
        // 父评论存在且属于同帖（review P1-4 楼层校验）
        SocialComment parent = comment(5L, 2L, 200L, null, "被回复的评论");
        when(socialCommentMapper.selectById(5L)).thenReturn(parent);
        when(socialCommentMapper.insert(any())).thenReturn(1);

        assertTrue(postServiceImpl.addComment("2", "100", "回复你", 5L, 200L));

        ArgumentCaptor<SocialComment> captor = ArgumentCaptor.forClass(SocialComment.class);
        verify(socialCommentMapper).insert(captor.capture());
        assertEquals(5L, captor.getValue().getParentId());
        assertEquals(200L, captor.getValue().getReplyToUserId());
    }

    @Test
    void getCommentsDeniesStranger() {
        SocialPost stranger = post(3L, 999L, 0);
        when(socialCacheService.getCachedPost("3")).thenReturn(null);
        when(socialPostMapper.selectById(3L)).thenReturn(stranger);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));

        assertThrows(XzllBusinessException.class,
                () -> postServiceImpl.getCommentsByPostId("3", "100", 1, 20));
        verify(socialCommentMapper, never()).selectPage(any(), any());
    }

    @Test
    void getCommentsAllowsFriend() {
        SocialPost friendPost = post(2L, 200L, 0);
        SocialComment comment = new SocialComment();
        comment.setId(1L);
        comment.setPostId(2L);
        comment.setUserId(100L);
        comment.setContent("hi");
        comment.setCreatedAt(LocalDateTime.now());

        Page<SocialComment> page = new Page<>(1, 20);
        page.setRecords(List.of(comment));

        when(socialCacheService.getCachedPost("2")).thenReturn(null);
        when(socialPostMapper.selectById(2L)).thenReturn(friendPost);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));
        when(socialCommentMapper.selectPage(any(), any())).thenReturn(page);

        List<CommentVO> result = postServiceImpl.getCommentsByPostId("2", "100", 1, 20);
        assertEquals(1, result.size());
    }

    @Test
    void getCommentsEnrichesReplyToNickname() {
        SocialPost friendPost = post(2L, 200L, 0);
        SocialComment comment = new SocialComment();
        comment.setId(1L);
        comment.setPostId(2L);
        comment.setUserId(100L);
        comment.setParentId(9L);
        comment.setReplyToUserId(300L);
        comment.setContent("回复你");
        comment.setCreatedAt(LocalDateTime.now());

        Page<SocialComment> page = new Page<>(1, 20);
        page.setRecords(List.of(comment));

        ImUserDO author = user(68L, "100", "阿航", "hang");
        ImUserDO replied = user(70L, "300", "被回复者", "replied");

        when(socialCacheService.getCachedPost("2")).thenReturn(null);
        when(socialPostMapper.selectById(2L)).thenReturn(friendPost);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));
        when(socialCommentMapper.selectPage(any(), any())).thenReturn(page);
        when(imUserMapper.selectList(any())).thenReturn(List.of(author, replied));

        List<CommentVO> result = postServiceImpl.getCommentsByPostId("2", "100", 1, 20);

        assertEquals(1, result.size());
        CommentVO vo = result.get(0);
        assertEquals("100", vo.getUserId());
        assertEquals("阿航", vo.getNickname());
        assertEquals(9L, vo.getParentId());
        assertEquals(300L, vo.getReplyToUserId());
        assertEquals("被回复者", vo.getReplyToNickname());
    }

    // ==================== 点赞列表 ====================

    @Test
    void getPostLikesReturnsEnrichedList() {
        SocialPost friendPost = post(2L, 200L, 0);
        SocialLike like = new SocialLike();
        like.setId(1L);
        like.setTargetId(2L);
        like.setUserId(300L);
        like.setTargetType(1);
        like.setCreatedAt(LocalDateTime.now());

        ImUserDO liker = user(70L, "300", "", "点赞者");

        when(socialCacheService.getCachedPost("2")).thenReturn(null);
        when(socialPostMapper.selectById(2L)).thenReturn(friendPost);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));
        when(socialLikeMapper.selectList(any())).thenReturn(List.of(like));
        when(imUserMapper.selectList(any())).thenReturn(List.of(liker));

        List<SocialLikeVO> result = postServiceImpl.getPostLikes("2", "100");

        assertEquals(1, result.size());
        assertEquals("300", result.get(0).getUserId());
        assertEquals("点赞者", result.get(0).getNickname());
        assertEquals("/avatar/300.png", result.get(0).getAvatar());
    }

    @Test
    void getPostLikesDeniesStranger() {
        SocialPost stranger = post(3L, 999L, 0);
        when(socialCacheService.getCachedPost("3")).thenReturn(null);
        when(socialPostMapper.selectById(3L)).thenReturn(stranger);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));

        assertThrows(XzllBusinessException.class, () -> postServiceImpl.getPostLikes("3", "100"));
        verify(socialLikeMapper, never()).selectList(any());
    }

    // ==================== 热门过滤 ====================

    @Test
    void getHotPostsFiltersNonFriend() {
        SocialPost own = post(1L, 100L, 0);
        SocialPost friendPost = post(2L, 200L, 0);
        SocialPost stranger = post(3L, 999L, 0);
        SocialPost publicPost = post(4L, 998L, 1);

        when(socialCacheService.getHotPostIds(0, 19)).thenReturn(List.of("1", "2", "3", "4"));
        when(socialPostMapper.selectBatchIds(any())).thenReturn(List.of(own, friendPost, stranger, publicPost));
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));

        List<SocialPostVO> result = postServiceImpl.getHotPosts("100", 1, 20);

        assertEquals(3, result.size());
        assertFalse(result.stream().anyMatch(p -> p.getId() == 3L));
    }

    // ==================== 仅自己可见（visibility=2） ====================

    @Test
    void getPostListKeepsOwnPrivateAndDropsFriendPrivate() {
        SocialPost ownPrivate = post(1L, 100L, 2);
        SocialPost friendPrivate = post(2L, 200L, 2);
        SocialPost friendOnly = post(3L, 200L, 0);
        SocialPost publicPost = post(4L, 998L, 1);

        Page<SocialPost> page = new Page<>(1, 20);
        page.setRecords(List.of(ownPrivate, friendPrivate, friendOnly, publicPost));

        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));
        when(socialPostMapper.selectPage(any(), any())).thenReturn(page);

        List<SocialPostVO> result = postServiceImpl.getPostList("100", 1, 20);

        assertEquals(3, result.size(), "本人私密+好友好友可见+公开，好友私密必须被过滤");
        assertTrue(result.stream().anyMatch(p -> p.getId() == 1L));
        assertFalse(result.stream().anyMatch(p -> p.getId() == 2L), "好友的仅自己动态不可见");
        assertTrue(result.stream().anyMatch(p -> p.getId() == 3L));
        assertTrue(result.stream().anyMatch(p -> p.getId() == 4L));
    }

    @Test
    void getPostListSqlFiltersPrivateAtDbLevel() {
        // SQL 层必须排除好友的仅自己动态（含 ne 分支），保证 DB 分页不被内存过滤破坏
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));
        when(socialPostMapper.selectPage(any(), any())).thenReturn(new Page<SocialPost>(1, 20));

        postServiceImpl.getPostList("100", 1, 20);

        ArgumentCaptor<Wrapper<SocialPost>> captor = ArgumentCaptor.forClass(Wrapper.class);
        verify(socialPostMapper).selectPage(any(), captor.capture());
        String sql = captor.getValue().getSqlSegment();
        assertTrue(sql.contains("visibility"), "SQL 应含 visibility 过滤: " + sql);
        assertTrue(sql.contains("user_id"), "SQL 应含 user_id 集合过滤: " + sql);
        // 可见性条件应出现 3 次：公开 eq + 私密 ne + 私密 eq（本人）
        assertTrue(sql.split("visibility").length - 1 >= 3, "SQL 应含三档条件: " + sql);
    }

    @Test
    void getPostByIdAllowsAuthorOwnPrivatePost() {
        SocialPost ownPrivate = post(1L, 100L, 2);
        when(socialCacheService.getCachedPost("1")).thenReturn(null);
        when(socialPostMapper.selectById(1L)).thenReturn(ownPrivate);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of());

        SocialPostVO result = postServiceImpl.getPostById("1", "100");

        assertNotNull(result);
        assertEquals(Integer.valueOf(2), result.getVisibility());
    }

    @Test
    void getPostByIdDeniesFriendOnPrivatePost() {
        SocialPost privatePost = post(9L, 200L, 2);
        when(socialCacheService.getCachedPost("9")).thenReturn(null);
        when(socialPostMapper.selectById(9L)).thenReturn(privatePost);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));

        XzllBusinessException e = assertThrows(XzllBusinessException.class,
                () -> postServiceImpl.getPostById("9", "100"));
        assertEquals(AnswerCode.FORBIDDEN.getCode(), e.getCode());
    }

    @Test
    void toggleLikeDeniesFriendOnPrivatePost() {
        SocialPost privatePost = post(9L, 200L, 2);
        when(socialCacheService.getCachedPost("9")).thenReturn(null);
        when(socialPostMapper.selectById(9L)).thenReturn(privatePost);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));

        assertThrows(XzllBusinessException.class, () -> postServiceImpl.toggleLike("9", "100"));
        verify(socialCacheService, never()).isLiked(any(), any());
    }

    @Test
    void addCommentDeniesFriendOnPrivatePost() {
        SocialPost privatePost = post(9L, 200L, 2);
        when(socialCacheService.getCachedPost("9")).thenReturn(null);
        when(socialPostMapper.selectById(9L)).thenReturn(privatePost);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));

        assertThrows(XzllBusinessException.class,
                () -> postServiceImpl.addComment("9", "100", "hi", null, null));
        verify(socialCommentMapper, never()).insert(any());
    }

    @Test
    void getPostLikesDeniesFriendOnPrivatePost() {
        SocialPost privatePost = post(9L, 200L, 2);
        when(socialCacheService.getCachedPost("9")).thenReturn(null);
        when(socialPostMapper.selectById(9L)).thenReturn(privatePost);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));

        assertThrows(XzllBusinessException.class, () -> postServiceImpl.getPostLikes("9", "100"));
        verify(socialLikeMapper, never()).selectList(any());
    }

    @Test
    void getPostByIdDeniesStrangerWithNullVisibility() {
        // 老数据缺失 visibility 按 0（仅好友可见）处理，陌生人仍越权
        SocialPost legacy = post(7L, 999L, null);
        when(socialCacheService.getCachedPost("7")).thenReturn(null);
        when(socialPostMapper.selectById(7L)).thenReturn(legacy);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of("200"));

        XzllBusinessException e = assertThrows(XzllBusinessException.class,
                () -> postServiceImpl.getPostById("7", "100"));
        assertEquals(AnswerCode.FORBIDDEN.getCode(), e.getCode());
    }

    @Test
    void getHotPostsExcludesPrivatePostEvenForAuthor() {
        // 私密不得上热点：作者本人的仅自己动态也不出现在热门列表
        SocialPost ownPrivate = post(1L, 100L, 2);
        SocialPost ownPublic = post(5L, 100L, 1);

        when(socialCacheService.getHotPostIds(0, 19)).thenReturn(List.of("1", "5"));
        when(socialPostMapper.selectBatchIds(any())).thenReturn(List.of(ownPrivate, ownPublic));
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of());

        List<SocialPostVO> result = postServiceImpl.getHotPosts("100", 1, 20);

        assertEquals(1, result.size());
        assertEquals(5L, result.get(0).getId());
    }

    // ==================== 发布可见性 ====================

    @Test
    void publishPostDefaultsVisibilityToFriendsOnly() {
        SocialPost p = post(null, 100L, null);
        when(socialPostMapper.insert(any())).thenReturn(1);

        assertTrue(postServiceImpl.publishPost(p));
        assertEquals(Integer.valueOf(0), p.getVisibility());
    }

    @Test
    void publishPostKeepsExplicitPublicVisibility() {
        SocialPost p = post(null, 100L, 1);
        when(socialPostMapper.insert(any())).thenReturn(1);

        assertTrue(postServiceImpl.publishPost(p));
        assertEquals(Integer.valueOf(1), p.getVisibility());
    }

    // ==================== feed 点赞名单 + 评论摘要 ====================

    private SocialLike like(Long targetId, Long userId, LocalDateTime at) {
        SocialLike l = new SocialLike();
        l.setTargetId(targetId);
        l.setUserId(userId);
        l.setTargetType(1);
        l.setCreatedAt(at);
        return l;
    }

    private SocialComment comment(Long id, Long postId, Long userId, Long replyToUserId, String content) {
        SocialComment c = new SocialComment();
        c.setId(id);
        c.setPostId(postId);
        c.setUserId(userId);
        c.setReplyToUserId(replyToUserId);
        c.setContent(content);
        c.setCreatedAt(LocalDateTime.now());
        return c;
    }

    @Test
    void getPostListFillsLikeUsersAscAndCommentSummary() {
        SocialPost own = post(1L, 100L, 0);
        Page<SocialPost> page = new Page<>(1, 20);
        page.setRecords(List.of(own));
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of());
        when(socialPostMapper.selectPage(any(), any())).thenReturn(page);

        LocalDateTime t = LocalDateTime.now();
        when(socialLikeMapper.selectList(any())).thenReturn(List.of(
                like(1L, 300L, t), like(1L, 400L, t.plusMinutes(1))));
        when(socialCommentMapper.selectList(any())).thenReturn(List.of(
                comment(11L, 1L, 300L, null, "第一条"),
                comment(12L, 1L, 400L, 300L, "回复第一条"),
                comment(13L, 1L, 100L, null, "第二条"),
                comment(14L, 1L, 100L, null, "第三条")));
        when(imUserMapper.selectList(any())).thenReturn(List.of(
                user(1L, "100", "作者", "author"),
                user(3L, "300", "张三", "zhangsan"),
                user(4L, "400", "李四", "lisi")));

        List<SocialPostVO> result = postServiceImpl.getPostList("100", 1, 20);

        assertEquals(1, result.size());
        SocialPostVO vo = result.get(0);
        // 点赞名单：正序、昵称
        assertEquals(List.of("张三", "李四"), vo.getLikeUsers());
        // 评论摘要：最多 3 条（最近），含回复目标昵称
        assertEquals(3, vo.getComments().size());
        CommentVO reply = vo.getComments().stream()
                .filter(c -> c.getReplyToUserId() != null).findFirst().orElseThrow();
        assertEquals("回复第一条", reply.getContent());
        assertEquals("张三", reply.getReplyToNickname());
        assertEquals("李四", reply.getNickname());
    }

    @Test
    void getPostListCapsLikeUsersAtTen() {
        SocialPost own = post(1L, 100L, 0);
        Page<SocialPost> page = new Page<>(1, 20);
        page.setRecords(List.of(own));
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of());
        when(socialPostMapper.selectPage(any(), any())).thenReturn(page);

        List<SocialLike> likes = new java.util.ArrayList<>();
        for (long i = 1; i <= 12; i++) {
            likes.add(like(1L, i, LocalDateTime.now().plusMinutes(i)));
        }
        when(socialLikeMapper.selectList(any())).thenReturn(likes);
        when(socialCommentMapper.selectList(any())).thenReturn(List.of());
        List<ImUserDO> likeUsers = new java.util.ArrayList<>();
        for (long i = 1; i <= 12; i++) {
            likeUsers.add(user(i, String.valueOf(i), "用户" + i, "user" + i));
        }
        when(imUserMapper.selectList(any())).thenReturn(likeUsers);

        List<SocialPostVO> result = postServiceImpl.getPostList("100", 1, 20);

        assertEquals(10, result.get(0).getLikeUsers().size());
        // 正序：取最早点赞的前 10 个
        assertEquals("用户1", result.get(0).getLikeUsers().get(0));
        assertEquals("用户10", result.get(0).getLikeUsers().get(9));
        assertTrue(result.get(0).getComments().isEmpty());
    }

    @Test
    void getPostByIdFillsInteractionsToo() {
        SocialPost own = post(1L, 100L, 0);
        when(socialCacheService.getCachedPost("1")).thenReturn(null);
        when(socialPostMapper.selectById(1L)).thenReturn(own);
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of());
        when(socialLikeMapper.selectList(any())).thenReturn(List.of(like(1L, 300L, LocalDateTime.now())));
        when(socialCommentMapper.selectList(any())).thenReturn(List.of(
                comment(11L, 1L, 300L, null, "赞一个")));
        when(imUserMapper.selectList(any())).thenReturn(List.of(
                user(1L, "100", "作者", "author"),
                user(3L, "300", "张三", "zhangsan")));

        SocialPostVO vo = postServiceImpl.getPostById("1", "100");

        assertEquals(List.of("张三"), vo.getLikeUsers());
        assertEquals(1, vo.getComments().size());
        assertEquals("赞一个", vo.getComments().get(0).getContent());
    }

    @Test
    void getPostListInteractionQueryFailsDoesNotBreakList() {
        SocialPost own = post(1L, 100L, 0);
        Page<SocialPost> page = new Page<>(1, 20);
        page.setRecords(List.of(own));
        when(friendQueryService.getAllFriendIds("100")).thenReturn(Set.of());
        when(socialPostMapper.selectPage(any(), any())).thenReturn(page);
        when(socialLikeMapper.selectList(any())).thenThrow(new RuntimeException("db down"));

        List<SocialPostVO> result = postServiceImpl.getPostList("100", 1, 20);

        assertEquals(1, result.size());
    }
}
