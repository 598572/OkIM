package com.xzll.social.service;

import com.baomidou.mybatisplus.extension.service.IService;
import com.xzll.social.entity.mysql.SocialPost;
import com.xzll.social.vo.CommentVO;
import com.xzll.social.vo.SocialLikeVO;
import com.xzll.social.vo.SocialPostVO;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026/3/28
 * @Description: 动态服务接口
 */
public interface PostService extends IService<SocialPost> {

    /**
     * 发布动态
     *
     * @param post 动态信息
     * @return 是否成功
     */
    boolean publishPost(SocialPost post);

    /**
     * 根据ID查询动态详情（带可见性校验：仅作者本人或作者好友可见，非法抛 XzllBusinessException）
     *
     * @param postId       动态ID
     * @param viewerUserId 查看者用户ID
     * @return 动态信息（含作者昵称头像）
     */
    SocialPostVO getPostById(String postId, String viewerUserId);

    /**
     * 删除动态
     *
     * @param postId 动态ID
     * @param userId 操作用户ID
     * @return 是否成功
     */
    boolean deletePost(String postId, String userId);

    /**
     * 查询动态列表（分页，含作者昵称头像）
     *
     * @param userId      当前用户ID
     * @param currentPage 当前页码
     * @param pageSize    每页大小
     * @return 动态列表
     */
    List<SocialPostVO> getPostList(String userId, int currentPage, int pageSize);

    /**
     * 点赞/取消点赞
     *
     * @param postId 动态ID
     * @param userId 用户ID
     * @return 是否成功
     */
    boolean toggleLike(String postId, String userId);

    /**
     * 评论动态
     *
     * @param postId        动态ID
     * @param userId        用户ID
     * @param content       评论内容
     * @param parentId      父评论ID（可为空）
     * @param replyToUserId 回复的目标用户ID（可为空）
     * @return 是否成功
     */
    boolean addComment(String postId, String userId, String content, Long parentId, Long replyToUserId);

    /**
     * 获取帖子的评论列表（分页，带可见性校验：仅作者本人或作者好友可见，含评论者昵称头像与回复楼层信息）
     *
     * @param postId       帖子ID
     * @param viewerUserId 查看者用户ID
     * @param currentPage  当前页码
     * @param pageSize     每页大小
     * @return 评论列表
     */
    List<CommentVO> getCommentsByPostId(String postId, String viewerUserId, int currentPage, int pageSize);

    /**
     * 获取帖子的点赞用户列表（带可见性校验，含点赞者昵称头像）
     *
     * @param postId       帖子ID
     * @param viewerUserId 查看者用户ID
     * @return 点赞用户列表（按点赞时间倒序）
     */
    List<SocialLikeVO> getPostLikes(String postId, String viewerUserId);

    /**
     * 获取热门动态（分页，按好友可见性过滤，含作者昵称头像）
     *
     * @param userId      当前用户ID
     * @param currentPage 当前页码
     * @param pageSize    每页大小
     * @return 热门动态列表
     */
    List<SocialPostVO> getHotPosts(String userId, int currentPage, int pageSize);
}
