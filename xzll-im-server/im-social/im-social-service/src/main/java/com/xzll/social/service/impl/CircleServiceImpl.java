package com.xzll.social.service.impl;

import cn.hutool.json.JSONUtil;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.baomidou.mybatisplus.extension.service.impl.ServiceImpl;
import com.xzll.social.entity.mysql.SocialCircle;
import com.xzll.social.entity.mysql.SocialCircleMember;
import com.xzll.social.entity.mysql.SocialPost;
import com.xzll.social.mapper.SocialCircleMapper;
import com.xzll.social.mapper.SocialCircleMemberMapper;
import com.xzll.social.mapper.SocialPostMapper;
import com.xzll.social.service.CircleService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026/3/28
 * @Description: 圈子服务实现
 */
@Service
@Slf4j
public class CircleServiceImpl extends ServiceImpl<SocialCircleMapper, SocialCircle> implements CircleService {

    @Resource
    private SocialCircleMapper socialCircleMapper;

    @Resource
    private SocialCircleMemberMapper socialCircleMemberMapper;

    @Resource
    private SocialPostMapper socialPostMapper;

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean createCircle(SocialCircle circle, String creatorId) {
        log.info("创建圈子_入参: {}, creatorId: {}", JSONUtil.toJsonStr(circle), creatorId);
        try {
            circle.setId(null);
            circle.setOwnerId(Long.parseLong(creatorId));
            int result = socialCircleMapper.insert(circle);

            // 创建者自动成为圈子成员（角色为圈主）
            SocialCircleMember member = new SocialCircleMember();
            member.setId(null);
            member.setCircleId(circle.getId());
            member.setUserId(Long.parseLong(creatorId));
            member.setRole(1); // 1-圈主
            socialCircleMemberMapper.insert(member);

            log.info("创建圈子_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("创建圈子失败", e);
            return false;
        }
    }

    @Override
    public SocialCircle getCircleById(String circleId) {
        log.info("查询圈子详情_circleId: {}", circleId);
        try {
            return socialCircleMapper.selectById(Long.parseLong(circleId));
        } catch (Exception e) {
            log.error("查询圈子详情失败", e);
            return null;
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean updateCircle(SocialCircle circle) {
        log.info("更新圈子_入参: {}", JSONUtil.toJsonStr(circle));
        try {
            int result = socialCircleMapper.updateById(circle);
            log.info("更新圈子_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("更新圈子失败", e);
            return false;
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean dissolveCircle(String circleId, String operatorId) {
        log.info("解散圈子_circleId: {}, operatorId: {}", circleId, operatorId);
        try {
            // 删除圈子成员
            LambdaQueryWrapper<SocialCircleMember> memberWrapper = Wrappers.lambdaQuery(SocialCircleMember.class)
                    .eq(SocialCircleMember::getCircleId, Long.parseLong(circleId));
            socialCircleMemberMapper.delete(memberWrapper);

            // 删除圈子
            LambdaQueryWrapper<SocialCircle> wrapper = Wrappers.lambdaQuery(SocialCircle.class)
                    .eq(SocialCircle::getId, Long.parseLong(circleId))
                    .eq(SocialCircle::getOwnerId, Long.parseLong(operatorId));
            int result = socialCircleMapper.delete(wrapper);
            log.info("解散圈子_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("解散圈子失败", e);
            return false;
        }
    }

    @Override
    public List<SocialCircle> getCircleList(int currentPage, int pageSize) {
        log.info("查询圈子列表_currentPage: {}, pageSize: {}", currentPage, pageSize);
        try {
            LambdaQueryWrapper<SocialCircle> wrapper = Wrappers.lambdaQuery(SocialCircle.class)
                    .orderByDesc(SocialCircle::getCreatedAt);
            Page<SocialCircle> page = new Page<>(currentPage, pageSize);
            return socialCircleMapper.selectPage(page, wrapper).getRecords();
        } catch (Exception e) {
            log.error("查询圈子列表失败", e);
            return List.of();
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean joinCircle(String circleId, String userId) {
        log.info("加入圈子_circleId: {}, userId: {}", circleId, userId);
        try {
            SocialCircleMember member = new SocialCircleMember();
            member.setId(null);
            member.setCircleId(Long.parseLong(circleId));
            member.setUserId(Long.parseLong(userId));
            member.setRole(3); // 3-普通成员
            int result = socialCircleMemberMapper.insert(member);
            log.info("加入圈子_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("加入圈子失败", e);
            return false;
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean quitCircle(String circleId, String userId) {
        log.info("退出圈子_circleId: {}, userId: {}", circleId, userId);
        try {
            LambdaQueryWrapper<SocialCircleMember> wrapper = Wrappers.lambdaQuery(SocialCircleMember.class)
                    .eq(SocialCircleMember::getCircleId, Long.parseLong(circleId))
                    .eq(SocialCircleMember::getUserId, Long.parseLong(userId));
            int result = socialCircleMemberMapper.delete(wrapper);
            log.info("退出圈子_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("退出圈子失败", e);
            return false;
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean removeMember(String circleId, String memberId, String operatorId) {
        log.info("踢出圈子成员_circleId: {}, memberId: {}, operatorId: {}", circleId, memberId, operatorId);
        try {
            LambdaQueryWrapper<SocialCircleMember> wrapper = Wrappers.lambdaQuery(SocialCircleMember.class)
                    .eq(SocialCircleMember::getCircleId, Long.parseLong(circleId))
                    .eq(SocialCircleMember::getUserId, Long.parseLong(memberId));
            int result = socialCircleMemberMapper.delete(wrapper);
            log.info("踢出圈子成员_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("踢出圈子成员失败", e);
            return false;
        }
    }

    @Override
    public List<SocialCircleMember> getCircleMembers(String circleId, int currentPage, int pageSize) {
        log.info("查询圈子成员_circleId: {}, currentPage: {}, pageSize: {}", circleId, currentPage, pageSize);
        try {
            LambdaQueryWrapper<SocialCircleMember> wrapper = Wrappers.lambdaQuery(SocialCircleMember.class)
                    .eq(SocialCircleMember::getCircleId, Long.parseLong(circleId))
                    .orderByDesc(SocialCircleMember::getJoinedAt);
            Page<SocialCircleMember> page = new Page<>(currentPage, pageSize);
            return socialCircleMemberMapper.selectPage(page, wrapper).getRecords();
        } catch (Exception e) {
            log.error("查询圈子成员失败", e);
            return List.of();
        }
    }

    @Override
    public List<SocialPost> getCirclePosts(String circleId, int currentPage, int pageSize) {
        log.info("查询圈子动态_circleId: {}, currentPage: {}, pageSize: {}", circleId, currentPage, pageSize);
        try {
            LambdaQueryWrapper<SocialPost> wrapper = Wrappers.lambdaQuery(SocialPost.class)
                    .eq(SocialPost::getCircleId, Long.parseLong(circleId))
                    .eq(SocialPost::getStatus, 1)
                    .orderByDesc(SocialPost::getCreatedAt);
            Page<SocialPost> page = new Page<>(currentPage, pageSize);
            return socialPostMapper.selectPage(page, wrapper).getRecords();
        } catch (Exception e) {
            log.error("查询圈子动态失败", e);
            return List.of();
        }
    }
}
