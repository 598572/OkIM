package com.xzll.social.controller;

import com.alibaba.fastjson.JSON;
import com.xzll.common.controller.BaseController;
import com.xzll.common.exception.XzllBusinessException;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.social.dto.CreateCommentAO;
import com.xzll.social.dto.CreatePostAO;
import com.xzll.social.entity.mysql.SocialPost;
import com.xzll.social.service.PostService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

/**
 * @Author: hzz
 * @Date: 2026-03-28
 * @Description: 动态（帖子）管理控制器
 */
@Slf4j
@RestController
@RequestMapping("/social/post")
@CrossOrigin
public class PostController extends BaseController {

    @Resource
    private PostService postService;

    /**
     * 发布动态
     *
     * @param createPostAO 发布动态请求参数
     * @return 动态ID
     */
    @PostMapping("/publish")
    public WebBaseResponse<Long> publishPost(@RequestBody CreatePostAO createPostAO) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[发布动态] userId={}, content={}", currentUserId, createPostAO.getContent());

        try {
            SocialPost post = new SocialPost();
            post.setUserId(Long.valueOf(currentUserId));
            post.setContent(createPostAO.getContent());
            post.setCircleId(createPostAO.getCircleId());
            post.setPostType(createPostAO.getPostType());
            post.setVisibility(createPostAO.getVisibility());
            post.setMediaUrls(createPostAO.getMediaUrls() != null ? JSON.toJSONString(createPostAO.getMediaUrls()) : null);
            post.setVoiceUrl(createPostAO.getVoiceUrl());
            post.setVoiceDuration(createPostAO.getVoiceDuration());
            boolean result = postService.publishPost(post);
            return result ? WebBaseResponse.returnResultSuccess(post.getId()) : WebBaseResponse.returnResultError("发布动态失败");
        } catch (Exception e) {
            log.error("[发布动态] 发布动态失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("发布动态失败：" + e.getMessage());
        }
    }

    /**
     * 获取动态列表（信息流）
     *
     * @param page 页码
     * @param size 每页数量
     * @return 动态列表
     */
    @GetMapping("/list")
    public WebBaseResponse<Object> getPostList(
            @RequestParam(defaultValue = "1") Integer page,
            @RequestParam(defaultValue = "20") Integer size) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[获取动态列表] userId={}, page={}, size={}", currentUserId, page, size);

        try {
            return WebBaseResponse.returnResultSuccess(postService.getPostList(currentUserId, page, size));
        } catch (Exception e) {
            log.error("[获取动态列表] 获取动态列表失败, userId={}", currentUserId, e);
            return WebBaseResponse.returnResultError("获取动态列表失败：" + e.getMessage());
        }
    }

    /**
     * 获取动态详情
     *
     * @param id 动态ID
     * @return 动态详情
     */
    @GetMapping("/detail/{id}")
    public WebBaseResponse<Object> getPostDetail(@PathVariable Long id) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[获取动态详情] userId={}, postId={}", currentUserId, id);

        try {
            return WebBaseResponse.returnResultSuccess(postService.getPostById(String.valueOf(id), currentUserId));
        } catch (XzllBusinessException e) {
            log.warn("[朋友圈权限] 获取动态详情无权限, userId={}, postId={}", currentUserId, id);
            return WebBaseResponse.returnResultError(e.getCode(), e.getMsg());
        } catch (Exception e) {
            log.error("[获取动态详情] 获取动态详情失败, userId={}, postId={}", currentUserId, id, e);
            return WebBaseResponse.returnResultError("获取动态详情失败：" + e.getMessage());
        }
    }

    /**
     * 点赞/取消点赞动态
     *
     * @param id 动态ID
     * @return 操作结果
     */
    @PostMapping("/like/{id}")
    public WebBaseResponse<Boolean> likePost(@PathVariable Long id) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[点赞动态] userId={}, postId={}", currentUserId, id);

        try {
            return WebBaseResponse.returnResultSuccess(postService.toggleLike(String.valueOf(id), currentUserId));
        } catch (XzllBusinessException e) {
            log.warn("[朋友圈权限] 点赞动态无权限, userId={}, postId={}", currentUserId, id);
            return WebBaseResponse.returnResultError(e.getCode(), e.getMsg());
        } catch (Exception e) {
            log.error("[点赞动态] 点赞动态失败, userId={}, postId={}", currentUserId, id, e);
            return WebBaseResponse.returnResultError("点赞操作失败：" + e.getMessage());
        }
    }

    /**
     * 评论动态
     *
     * @param createCommentAO 评论请求参数
     * @return 评论ID
     */
    @PostMapping("/comment")
    public WebBaseResponse<Long> commentPost(@RequestBody CreateCommentAO createCommentAO) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[评论动态] userId={}, postId={}, parentId={}, replyToUserId={}, content={}",
                currentUserId, createCommentAO.getPostId(), createCommentAO.getParentId(),
                createCommentAO.getReplyToUserId(), createCommentAO.getContent());

        try {
            boolean result = postService.addComment(String.valueOf(createCommentAO.getPostId()), currentUserId,
                    createCommentAO.getContent(), createCommentAO.getParentId(), createCommentAO.getReplyToUserId());
            return result ? WebBaseResponse.returnResultSuccess() : WebBaseResponse.returnResultError("评论动态失败");
        } catch (XzllBusinessException e) {
            log.warn("[朋友圈权限] 评论动态无权限, userId={}, postId={}", currentUserId, createCommentAO.getPostId());
            return WebBaseResponse.returnResultError(e.getCode(), e.getMsg());
        } catch (Exception e) {
            log.error("[评论动态] 评论动态失败, userId={}, postId={}", currentUserId, createCommentAO.getPostId(), e);
            return WebBaseResponse.returnResultError("评论动态失败：" + e.getMessage());
        }
    }

    /**
     * 获取动态评论列表
     *
     * @param postId 动态ID
     * @param page   页码
     * @param size   每页数量
     * @return 评论列表
     */
    @GetMapping("/comments/{postId}")
    public WebBaseResponse<Object> getComments(
            @PathVariable Long postId,
            @RequestParam(defaultValue = "1") Integer page,
            @RequestParam(defaultValue = "20") Integer size) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[获取评论列表] userId={}, postId={}, page={}, size={}", currentUserId, postId, page, size);

        try {
            return WebBaseResponse.returnResultSuccess(postService.getCommentsByPostId(String.valueOf(postId), currentUserId, page, size));
        } catch (XzllBusinessException e) {
            log.warn("[朋友圈权限] 获取评论列表无权限, userId={}, postId={}", currentUserId, postId);
            return WebBaseResponse.returnResultError(e.getCode(), e.getMsg());
        } catch (Exception e) {
            log.error("[获取评论列表] 获取评论列表失败, userId={}, postId={}", currentUserId, postId, e);
            return WebBaseResponse.returnResultError("获取评论列表失败：" + e.getMessage());
        }
    }

    /**
     * 获取动态点赞用户列表
     *
     * @param postId 动态ID
     * @return 点赞用户列表 [{userId, nickname, avatar, createdAt}]
     */
    @GetMapping("/likes/{postId}")
    public WebBaseResponse<Object> getPostLikes(@PathVariable Long postId) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[获取点赞列表] userId={}, postId={}", currentUserId, postId);

        try {
            return WebBaseResponse.returnResultSuccess(postService.getPostLikes(String.valueOf(postId), currentUserId));
        } catch (XzllBusinessException e) {
            log.warn("[朋友圈权限] 获取点赞列表无权限, userId={}, postId={}", currentUserId, postId);
            return WebBaseResponse.returnResultError(e.getCode(), e.getMsg());
        } catch (Exception e) {
            log.error("[获取点赞列表] 获取点赞列表失败, userId={}, postId={}", currentUserId, postId, e);
            return WebBaseResponse.returnResultError("获取点赞列表失败：" + e.getMessage());
        }
    }

    /**
     * 删除自己的动态
     *
     * @param id 动态ID
     * @return 操作结果
     */
    @DeleteMapping("/{id}")
    public WebBaseResponse<Boolean> deletePost(@PathVariable Long id) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[删除动态] userId={}, postId={}", currentUserId, id);

        try {
            return WebBaseResponse.returnResultSuccess(postService.deletePost(String.valueOf(id), currentUserId));
        } catch (Exception e) {
            log.error("[删除动态] 删除动态失败, userId={}, postId={}", currentUserId, id, e);
            return WebBaseResponse.returnResultError("删除动态失败：" + e.getMessage());
        }
    }
}
