package com.xzll.social.service;

import com.baomidou.mybatisplus.extension.service.IService;
import com.xzll.social.entity.mysql.SocialCircle;
import com.xzll.social.entity.mysql.SocialCircleMember;
import com.xzll.social.entity.mysql.SocialPost;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026/3/28
 * @Description: 圈子服务接口
 */
public interface CircleService extends IService<SocialCircle> {

    /**
     * 创建圈子
     *
     * @param circle   圈子信息
     * @param creatorId 创建者ID
     * @return 是否成功
     */
    boolean createCircle(SocialCircle circle, String creatorId);

    /**
     * 根据ID查询圈子详情
     *
     * @param circleId 圈子ID
     * @return 圈子信息
     */
    SocialCircle getCircleById(String circleId);

    /**
     * 更新圈子信息
     *
     * @param circle 圈子信息
     * @return 是否成功
     */
    boolean updateCircle(SocialCircle circle);

    /**
     * 解散圈子
     *
     * @param circleId  圈子ID
     * @param operatorId 操作者ID（圈主）
     * @return 是否成功
     */
    boolean dissolveCircle(String circleId, String operatorId);

    /**
     * 查询圈子列表（分页）
     *
     * @param currentPage 当前页码
     * @param pageSize    每页大小
     * @return 圈子列表
     */
    List<SocialCircle> getCircleList(int currentPage, int pageSize);

    /**
     * 加入圈子
     *
     * @param circleId 圈子ID
     * @param userId   用户ID
     * @return 是否成功
     */
    boolean joinCircle(String circleId, String userId);

    /**
     * 退出圈子
     *
     * @param circleId 圈子ID
     * @param userId   用户ID
     * @return 是否成功
     */
    boolean quitCircle(String circleId, String userId);

    /**
     * 踢出圈子成员
     *
     * @param circleId  圈子ID
     * @param memberId  成员ID
     * @param operatorId 操作者ID
     * @return 是否成功
     */
    boolean removeMember(String circleId, String memberId, String operatorId);

    /**
     * 获取圈子成员列表（分页）
     */
    List<SocialCircleMember> getCircleMembers(String circleId, int currentPage, int pageSize);

    /**
     * 获取圈子内的动态列表（分页）
     */
    List<SocialPost> getCirclePosts(String circleId, int currentPage, int pageSize);
}
