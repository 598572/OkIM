package com.xzll.social.service.impl;

import cn.hutool.json.JSONUtil;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.baomidou.mybatisplus.extension.service.impl.ServiceImpl;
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
import com.xzll.social.service.PostService;
import com.xzll.social.service.SocialCacheService;
import com.xzll.social.util.PostVisibility;
import com.xzll.social.vo.CommentVO;
import com.xzll.social.vo.SocialLikeVO;
import com.xzll.social.vo.SocialPostVO;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.apache.commons.lang3.StringUtils;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Collection;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;

/**
 * @Author: hzz
 * @Date: 2026/3/28
 * @Description: 动态服务实现
 */
@Service
@Slf4j
public class PostServiceImpl extends ServiceImpl<SocialPostMapper, SocialPost> implements PostService {

    @Resource
    private SocialPostMapper socialPostMapper;

    @Resource
    private SocialCommentMapper socialCommentMapper;

    @Resource
    private SocialLikeMapper socialLikeMapper;

    @Resource
    private ImUserMapper imUserMapper;

    @Resource
    private SocialCacheService socialCacheService;

    @Resource
    private FriendQueryService friendQueryService;

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean publishPost(SocialPost post) {
        log.info("发布动态_入参: {}", JSONUtil.toJsonStr(post));
        try {
            // 可见性默认仅好友可见（0）
            if (post.getVisibility() == null) {
                post.setVisibility(PostVisibility.FRIENDS_ONLY);
            }
            post.setId(null);
            int result = socialPostMapper.insert(post);
            if (result > 0) {
                // 仅自己可见动态不入热门（私密不得上热点）
                if (PostVisibility.isPrivate(post)) {
                    log.info("发布动态_仅自己可见, 不入热门ZSet: {}", post.getId());
                } else {
                    // 加入热门帖子ZSet（初始score基于时间）
                    double initialScore = LocalDateTime.now().toEpochSecond(ZoneOffset.UTC);
                    socialCacheService.addHotPost(String.valueOf(post.getId()), initialScore);
                }
            }
            log.info("发布动态_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("发布动态失败", e);
            return false;
        }
    }

    @Override
    public SocialPostVO getPostById(String postId, String viewerUserId) {
        SocialPost post = getPostById(postId);
        checkVisibleOrThrow(post, postId, viewerUserId);
        Map<String, ImUserDO> userMap = queryUserMap(List.of(post.getUserId()));
        SocialPostVO vo = toPostVO(post, userMap);
        attachInteractions(List.of(vo), List.of(post), userMap);
        return vo;
    }

    /**
     * 无权限校验的底层查询（cache-aside），仅供内部可见性校验使用。
     */
    public SocialPost getPostById(String postId) {
        log.info("查询动态详情_postId: {}", postId);
        try {
            // cache-aside: 先查缓存
            String cached = socialCacheService.getCachedPost(postId);
            if (cached != null) {
                return JSONUtil.toBean(cached, SocialPost.class);
            }

            // 缓存miss，查DB
            SocialPost post = socialPostMapper.selectById(Long.parseLong(postId));
            if (post != null) {
                socialCacheService.setCachedPost(postId, JSONUtil.toJsonStr(post));
            }
            return post;
        } catch (Exception e) {
            log.error("查询动态详情失败", e);
            // 缓存异常时直接查DB
            try {
                return socialPostMapper.selectById(Long.parseLong(postId));
            } catch (Exception ex) {
                log.error("查询动态详情DB也失败", ex);
                return null;
            }
        }
    }

    /**
     * 逐接口可见性校验：作者是当前用户或当前用户好友（公开动态除外），非法抛业务异常（FORBIDDEN）。
     */
    private void checkPostAccessible(String postId, String viewerUserId) {
        checkVisibleOrThrow(getPostById(postId), postId, viewerUserId);
    }

    private void checkVisibleOrThrow(SocialPost post, String postId, String viewerUserId) {
        Set<String> friendIds = friendQueryService.getAllFriendIds(viewerUserId);
        if (!PostVisibility.isVisibleTo(post, viewerUserId, friendIds)) {
            log.warn("[朋友圈权限] 无权限访问动态_postId: {}, viewerUserId: {}", postId, viewerUserId);
            throw new XzllBusinessException(AnswerCode.FORBIDDEN);
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean deletePost(String postId, String userId) {
        log.info("删除动态_postId: {}, userId: {}", postId, userId);
        try {
            LambdaQueryWrapper<SocialPost> wrapper = Wrappers.lambdaQuery(SocialPost.class)
                    .eq(SocialPost::getId, Long.parseLong(postId))
                    .eq(SocialPost::getUserId, Long.parseLong(userId));
            int result = socialPostMapper.delete(wrapper);
            if (result > 0) {
                // 删除缓存
                socialCacheService.removeCachedPost(postId);
                socialCacheService.removeHotPost(postId);
            }
            log.info("删除动态_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("删除动态失败", e);
            return false;
        }
    }

    @Override
    public List<SocialPostVO> getPostList(String userId, int currentPage, int pageSize) {
        log.info("查询动态列表_userId: {}, currentPage: {}, pageSize: {}", userId, currentPage, pageSize);
        try {
            Set<String> friendIds = friendQueryService.getAllFriendIds(userId);
            // SQL 层过滤三档：公开(1) OR 非私密的(本人+好友) OR 本人私密(2)，
            // 好友的私密动态在 SQL 层排除，保证分页在 DB 层完成（内存过滤只兜底）
            List<Long> visibleUserIds = buildVisibleUserIds(userId, friendIds);
            long viewerLongId = Long.parseLong(userId);
            LambdaQueryWrapper<SocialPost> wrapper = Wrappers.lambdaQuery(SocialPost.class)
                    .eq(SocialPost::getStatus, 1)
                    .and(w -> w.eq(SocialPost::getVisibility, PostVisibility.PUBLIC)
                            .or(o -> o.ne(SocialPost::getVisibility, PostVisibility.PRIVATE)
                                    .in(SocialPost::getUserId, visibleUserIds))
                            .or(o -> o.eq(SocialPost::getVisibility, PostVisibility.PRIVATE)
                                    .eq(SocialPost::getUserId, viewerLongId)))
                    .orderByDesc(SocialPost::getCreatedAt);
            Page<SocialPost> page = new Page<>(currentPage, pageSize);
            List<SocialPost> records = socialPostMapper.selectPage(page, wrapper).getRecords();
            // 兜底二次过滤：与可见性纯函数规则双保险
            List<SocialPost> visible = records.stream()
                    .filter(p -> PostVisibility.isVisibleTo(p, userId, friendIds))
                    .toList();
            // 批量补作者昵称头像（一次 IN 查询，避免 N+1）
            Map<String, ImUserDO> userMap = queryUserMap(visible.stream().map(SocialPost::getUserId).toList());
            List<SocialPostVO> vos = visible.stream().map(p -> toPostVO(p, userMap)).toList();
            attachInteractions(vos, visible, userMap);
            return vos;
        } catch (Exception e) {
            log.error("查询动态列表失败", e);
            return List.of();
        }
    }

    /**
     * 可见用户ID集合 = 本人 + 好友（好友ID非数字的跳过）。
     */
    private List<Long> buildVisibleUserIds(String userId, Set<String> friendIds) {
        List<Long> visibleUserIds = new ArrayList<>();
        visibleUserIds.add(Long.parseLong(userId));
        for (String friendId : friendIds) {
            try {
                visibleUserIds.add(Long.parseLong(friendId));
            } catch (NumberFormatException e) {
                log.warn("好友ID非数字，跳过: {}", friendId);
            }
        }
        return visibleUserIds;
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean toggleLike(String postId, String userId) {
        log.info("点赞/取消点赞_postId: {}, userId: {}", postId, userId);
        checkPostAccessible(postId, userId);
        try {
            // 优先使用Redis Set操作
            boolean liked = socialCacheService.isLiked(postId, userId);
            if (liked) {
                socialCacheService.unlike(postId, userId);
                // 写穿MySQL删除点赞记录（幂等），保证点赞用户列表完整
                removeLikeFromDB(postId, userId);
                log.info("取消点赞成功(Redis)");
            } else {
                socialCacheService.like(postId, userId);
                // 写穿MySQL插入点赞记录（幂等），保证点赞用户列表完整
                insertLikeToDB(postId, userId);
                log.info("点赞成功(Redis)");
            }
            // 更新热帖score
            long count = socialCacheService.getLikeCount(postId);
            if (count >= 0) {
                double score = count * 10 + LocalDateTime.now().toEpochSecond(ZoneOffset.UTC);
                socialCacheService.addHotPost(postId, score);
            }
            return true;
        } catch (Exception e) {
            log.warn("【社交缓存】Redis点赞操作失败，降级到MySQL", e);
            return toggleLikeFromDB(postId, userId);
        }
    }

    private boolean toggleLikeFromDB(String postId, String userId) {
        LambdaQueryWrapper<SocialLike> wrapper = Wrappers.lambdaQuery(SocialLike.class)
                .eq(SocialLike::getTargetId, Long.parseLong(postId))
                .eq(SocialLike::getUserId, Long.parseLong(userId))
                .eq(SocialLike::getTargetType, 1);
        SocialLike existingLike = socialLikeMapper.selectOne(wrapper);

        if (existingLike != null) {
            socialLikeMapper.deleteById(existingLike.getId());
            log.info("取消点赞成功(DB)");
            return true;
        } else {
            SocialLike like = new SocialLike();
            like.setId(null);
            like.setTargetId(Long.parseLong(postId));
            like.setUserId(Long.parseLong(userId));
            like.setTargetType(1);
            socialLikeMapper.insert(like);
            log.info("点赞成功(DB)");
            return true;
        }
    }

    /**
     * 点赞写穿MySQL（幂等，失败不影响主流程）。
     */
    private void insertLikeToDB(String postId, String userId) {
        try {
            LambdaQueryWrapper<SocialLike> existsWrapper = Wrappers.lambdaQuery(SocialLike.class)
                    .eq(SocialLike::getTargetId, Long.parseLong(postId))
                    .eq(SocialLike::getUserId, Long.parseLong(userId))
                    .eq(SocialLike::getTargetType, 1);
            if (socialLikeMapper.selectCount(existsWrapper) > 0) {
                return;
            }
            SocialLike like = new SocialLike();
            like.setId(null);
            like.setTargetId(Long.parseLong(postId));
            like.setUserId(Long.parseLong(userId));
            like.setTargetType(1);
            socialLikeMapper.insert(like);
        } catch (Exception e) {
            log.warn("【点赞写穿】MySQL插入点赞记录失败(不影响主流程), postId: {}, userId: {}", postId, userId, e);
        }
    }

    /**
     * 取消点赞写穿MySQL（幂等，失败不影响主流程）。
     */
    private void removeLikeFromDB(String postId, String userId) {
        try {
            LambdaQueryWrapper<SocialLike> wrapper = Wrappers.lambdaQuery(SocialLike.class)
                    .eq(SocialLike::getTargetId, Long.parseLong(postId))
                    .eq(SocialLike::getUserId, Long.parseLong(userId))
                    .eq(SocialLike::getTargetType, 1);
            socialLikeMapper.delete(wrapper);
        } catch (Exception e) {
            log.warn("【点赞写穿】MySQL删除点赞记录失败(不影响主流程), postId: {}, userId: {}", postId, userId, e);
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean addComment(String postId, String userId, String content, Long parentId, Long replyToUserId) {
        log.info("评论动态_postId: {}, userId: {}, parentId: {}, replyToUserId: {}", postId, userId, parentId, replyToUserId);
        checkPostAccessible(postId, userId);
        // 楼层校验（review P1-4）：parentId==0 归一化 null；parentId 必须存在且属于同一帖；
        // replyToUserId 与父评论作者不一致时置空，防楼层数据污染
        if (parentId != null && parentId == 0) {
            parentId = null;
        }
        if (parentId != null) {
            SocialComment parent = socialCommentMapper.selectById(parentId);
            if (parent == null || !parent.getPostId().equals(Long.parseLong(postId))) {
                log.warn("评论动态_父评论校验失败 postId: {}, parentId: {}", postId, parentId);
                return false;
            }
            if (replyToUserId != null && !parent.getUserId().equals(replyToUserId)) {
                log.warn("评论动态_replyTo 与父评论作者不一致, 已置空: postId: {}, replyToUserId: {}", postId, replyToUserId);
                replyToUserId = null;
            }
        } else {
            replyToUserId = null;
        }
        try {
            SocialComment comment = new SocialComment();
            comment.setId(null);
            comment.setPostId(Long.parseLong(postId));
            comment.setUserId(Long.parseLong(userId));
            comment.setParentId(parentId);
            comment.setReplyToUserId(replyToUserId);
            comment.setContent(content);
            int result = socialCommentMapper.insert(comment);
            if (result > 0) {
                // 删除帖子详情缓存（commentCount变了）
                socialCacheService.removeCachedPost(postId);
                // 更新热帖score
                SocialPost post = socialPostMapper.selectById(Long.parseLong(postId));
                if (post != null) {
                    double score = post.getLikeCount() * 10 + post.getCommentCount() * 5
                            + post.getCreatedAt().toEpochSecond(ZoneOffset.UTC);
                    socialCacheService.addHotPost(postId, score);
                }
            }
            log.info("评论动态_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("评论动态失败", e);
            return false;
        }
    }

    @Override
    public List<CommentVO> getCommentsByPostId(String postId, String viewerUserId, int currentPage, int pageSize) {
        log.info("查询评论列表_postId: {}, currentPage: {}, pageSize: {}", postId, currentPage, pageSize);
        checkPostAccessible(postId, viewerUserId);
        try {
            LambdaQueryWrapper<SocialComment> wrapper = Wrappers.lambdaQuery(SocialComment.class)
                    .eq(SocialComment::getPostId, Long.parseLong(postId))
                    .orderByDesc(SocialComment::getCreatedAt);
            Page<SocialComment> page = new Page<>(currentPage, pageSize);
            List<SocialComment> records = socialCommentMapper.selectPage(page, wrapper).getRecords();
            if (records.isEmpty()) {
                return List.of();
            }
            // 批量补评论者 + 被回复者昵称头像（一次 IN 查询，避免 N+1）
            List<Long> userIds = new ArrayList<>();
            for (SocialComment c : records) {
                userIds.add(c.getUserId());
                if (c.getReplyToUserId() != null) {
                    userIds.add(c.getReplyToUserId());
                }
            }
            Map<String, ImUserDO> userMap = queryUserMap(userIds);
            return records.stream().map(c -> toCommentVO(c, userMap)).toList();
        } catch (Exception e) {
            log.error("查询评论列表失败", e);
            return List.of();
        }
    }

    @Override
    public List<SocialLikeVO> getPostLikes(String postId, String viewerUserId) {
        log.info("查询点赞列表_postId: {}, viewerUserId: {}", postId, viewerUserId);
        checkPostAccessible(postId, viewerUserId);
        LambdaQueryWrapper<SocialLike> wrapper = Wrappers.lambdaQuery(SocialLike.class)
                .eq(SocialLike::getTargetId, Long.parseLong(postId))
                .eq(SocialLike::getTargetType, 1)
                .orderByDesc(SocialLike::getCreatedAt);
        List<SocialLike> likes = socialLikeMapper.selectList(wrapper);
        if (likes.isEmpty()) {
            return List.of();
        }
        // 批量补点赞者昵称头像（一次 IN 查询，避免 N+1）
        Map<String, ImUserDO> userMap = queryUserMap(likes.stream().map(SocialLike::getUserId).toList());
        return likes.stream().map(l -> {
            ImUserDO user = userMap.get(String.valueOf(l.getUserId()));
            SocialLikeVO vo = new SocialLikeVO();
            vo.setUserId(user != null ? user.getUserId() : String.valueOf(l.getUserId()));
            vo.setNickname(resolveNickname(user));
            vo.setAvatar(user != null ? user.getHeadImage() : null);
            vo.setCreatedAt(l.getCreatedAt());
            return vo;
        }).toList();
    }

    @Override
    public List<SocialPostVO> getHotPosts(String userId, int currentPage, int pageSize) {
        log.info("查询热门动态_userId: {}, currentPage: {}, pageSize: {}", userId, currentPage, pageSize);
        // 好友查询失败时降级为空集合（fail-closed），热门只出公开动态与本人动态
        Set<String> friendIds = friendQueryService.getAllFriendIds(userId);
        try {
            int start = (currentPage - 1) * pageSize;
            int end = start + pageSize - 1;
            List<String> hotIds = socialCacheService.getHotPostIds(start, end);
            if (!hotIds.isEmpty()) {
                List<SocialPost> posts = socialPostMapper.selectBatchIds(
                        hotIds.stream().map(Long::parseLong).toList()
                );
                // 保持ZSet顺序
                Map<String, SocialPost> postMap = new HashMap<>();
                for (SocialPost p : posts) {
                    postMap.put(String.valueOf(p.getId()), p);
                }
                List<SocialPost> ordered = new ArrayList<>();
                for (String id : hotIds) {
                    SocialPost p = postMap.get(id);
                    // 私密不得上热点：仅自己可见动态对任何人（含作者）都不出热门
                    if (p != null && p.getStatus() == 1 && !PostVisibility.isPrivate(p)
                            && PostVisibility.isVisibleTo(p, userId, friendIds)) {
                        ordered.add(p);
                    }
                }
                // 批量补作者昵称头像（一次 IN 查询，避免 N+1）
                Map<String, ImUserDO> userMap = queryUserMap(ordered.stream().map(SocialPost::getUserId).toList());
                return ordered.stream().map(p -> toPostVO(p, userMap)).toList();
            }
        } catch (Exception e) {
            log.warn("【社交缓存】Redis热门帖子查询失败，降级到MySQL", e);
        }

        // fallback: DB查询（SQL 层好友过滤）
        return getHotPostsFromDB(userId, friendIds, currentPage, pageSize);
    }

    private List<SocialPostVO> getHotPostsFromDB(String userId, Set<String> friendIds, int currentPage, int pageSize) {
        List<Long> visibleUserIds = buildVisibleUserIds(userId, friendIds);
        LambdaQueryWrapper<SocialPost> wrapper = Wrappers.lambdaQuery(SocialPost.class)
                .eq(SocialPost::getStatus, 1)
                // 私密不得上热点：热门一律排除仅自己可见动态
                .ne(SocialPost::getVisibility, PostVisibility.PRIVATE)
                .and(w -> w.eq(SocialPost::getVisibility, PostVisibility.PUBLIC)
                        .or().in(SocialPost::getUserId, visibleUserIds))
                .ge(SocialPost::getCreatedAt, LocalDateTime.now().minusDays(7))
                .orderByDesc(SocialPost::getLikeCount)
                .orderByDesc(SocialPost::getCommentCount)
                .orderByDesc(SocialPost::getCreatedAt);
        Page<SocialPost> page = new Page<>(currentPage, pageSize);
        List<SocialPost> records = socialPostMapper.selectPage(page, wrapper).getRecords();
        // 批量补作者昵称头像（一次 IN 查询，避免 N+1）
        Map<String, ImUserDO> userMap = queryUserMap(records.stream().map(SocialPost::getUserId).toList());
        return records.stream().map(p -> toPostVO(p, userMap)).toList();
    }

    // ==================== 用户昵称头像 join 辅助 ====================

    /**
     * 批量查询用户信息（一次 IN 查询，避免 N+1），key 为 im_user.user_id（12位业务ID）。
     * social_post/social_comment/social_like 的 user_id 列存的都是业务ID，与 im_user.user_id 对齐。
     */
    private Map<String, ImUserDO> queryUserMap(Collection<Long> userIds) {
        List<String> bizIds = userIds.stream()
                .filter(Objects::nonNull)
                .map(String::valueOf)
                .distinct()
                .toList();
        if (bizIds.isEmpty()) {
            return Map.of();
        }
        List<ImUserDO> users = imUserMapper.selectList(
                Wrappers.lambdaQuery(ImUserDO.class).in(ImUserDO::getUserId, bizIds));
        Map<String, ImUserDO> userMap = new HashMap<>();
        for (ImUserDO user : users) {
            if (user != null && StringUtils.isNotBlank(user.getUserId())) {
                userMap.put(user.getUserId(), user);
            }
        }
        return userMap;
    }

    /**
     * 昵称规则：user_full_name 为空则取 user_name。
     */
    private String resolveNickname(ImUserDO user) {
        if (user == null) {
            return null;
        }
        return StringUtils.isNotBlank(user.getUserFullName()) ? user.getUserFullName() : user.getUserName();
    }

    private SocialPostVO toPostVO(SocialPost post, Map<String, ImUserDO> userMap) {
        ImUserDO user = userMap.get(String.valueOf(post.getUserId()));
        SocialPostVO vo = SocialPostVO.from(post);
        if (user != null) {
            vo.setUserId(user.getUserId());
            vo.setNickname(resolveNickname(user));
            vo.setAvatar(user.getHeadImage());
        } else {
            // 用户不存在时兜底：保留原 user_id 数值，昵称头像置空
            vo.setNickname(null);
            vo.setAvatar(null);
        }
        return vo;
    }

    /**
     * 批量补点赞名单 + 评论摘要（一次 IN 查询，避免 N+1）：
     * likeUsers 取点赞时间正序前 10 个昵称；comments 取最近 3 条（含回复目标昵称）。
     * 查询失败不影响主流程（feed 降级为无点赞墙/评论摘要）。
     */
    private void attachInteractions(List<SocialPostVO> vos, List<SocialPost> posts, Map<String, ImUserDO> userMap) {
        if (vos.isEmpty()) {
            return;
        }
        try {
            List<Long> postIds = posts.stream().map(SocialPost::getId).toList();
            // 点赞名单：正序取前 10
            List<SocialLike> likes = socialLikeMapper.selectList(
                    Wrappers.lambdaQuery(SocialLike.class)
                            .in(SocialLike::getTargetId, postIds)
                            .eq(SocialLike::getTargetType, 1)
                            .orderByAsc(SocialLike::getCreatedAt));
            // 评论摘要：倒序查全量后按帖取最近 3 条
            List<SocialComment> comments = socialCommentMapper.selectList(
                    Wrappers.lambdaQuery(SocialComment.class)
                            .in(SocialComment::getPostId, postIds)
                            .orderByDesc(SocialComment::getCreatedAt));
            // 补齐点赞人/评论者/被回复者的昵称头像（一次 IN 查询）
            List<Long> interactionUserIds = new ArrayList<>();
            for (SocialLike l : likes) {
                interactionUserIds.add(l.getUserId());
            }
            for (SocialComment c : comments) {
                interactionUserIds.add(c.getUserId());
                if (c.getReplyToUserId() != null) {
                    interactionUserIds.add(c.getReplyToUserId());
                }
            }
            Map<String, ImUserDO> interactionUserMap = new HashMap<>(userMap);
            queryUserMap(interactionUserIds).forEach(interactionUserMap::putIfAbsent);

            Map<Long, List<SocialLike>> likesByPost = new HashMap<>();
            for (SocialLike l : likes) {
                likesByPost.computeIfAbsent(l.getTargetId(), k -> new ArrayList<>()).add(l);
            }
            Map<Long, List<SocialComment>> commentsByPost = new HashMap<>();
            for (SocialComment c : comments) {
                commentsByPost.computeIfAbsent(c.getPostId(), k -> new ArrayList<>()).add(c);
            }

            for (int i = 0; i < posts.size(); i++) {
                SocialPost post = posts.get(i);
                SocialPostVO vo = vos.get(i);
                List<SocialLike> postLikes = likesByPost.getOrDefault(post.getId(), List.of());
                vo.setLikeUsers(postLikes.stream()
                        .limit(10)
                        .map(l -> {
                            ImUserDO u = interactionUserMap.get(String.valueOf(l.getUserId()));
                            return resolveNickname(u);
                        })
                        .filter(StringUtils::isNotBlank)
                        .toList());
                List<SocialComment> postComments = commentsByPost.getOrDefault(post.getId(), List.of());
                vo.setComments(postComments.stream()
                        .limit(3)
                        .map(c -> toCommentVO(c, interactionUserMap))
                        .toList());
            }
        } catch (Exception e) {
            log.warn("【feed互动摘要】批量补点赞名单/评论摘要失败(不影响列表主流程)", e);
        }
    }

    private CommentVO toCommentVO(SocialComment comment, Map<String, ImUserDO> userMap) {
        ImUserDO author = userMap.get(String.valueOf(comment.getUserId()));
        CommentVO vo = CommentVO.from(comment);
        if (author != null) {
            vo.setUserId(author.getUserId());
            vo.setNickname(resolveNickname(author));
            vo.setAvatar(author.getHeadImage());
        } else {
            vo.setNickname(null);
            vo.setAvatar(null);
        }
        if (comment.getReplyToUserId() != null) {
            ImUserDO replyToUser = userMap.get(String.valueOf(comment.getReplyToUserId()));
            vo.setReplyToNickname(resolveNickname(replyToUser));
        }
        return vo;
    }
}
