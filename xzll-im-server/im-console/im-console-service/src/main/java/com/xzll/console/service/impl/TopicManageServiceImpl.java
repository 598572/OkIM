package com.xzll.console.service.impl;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.xzll.console.entity.SocialTopicDO;
import com.xzll.console.mapper.SocialTopicMapper;
import com.xzll.console.service.TopicManageService;
import com.xzll.console.vo.SocialTopicVO;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.BeanUtils;
import org.springframework.stereotype.Service;
import org.springframework.util.StringUtils;

import java.util.List;
import java.util.stream.Collectors;

/**
 * 话题管理服务实现（直查 im-social 共享表 social_topic）
 *
 * @author xzll
 */
@Slf4j
@Service
public class TopicManageServiceImpl implements TopicManageService {

    @Resource
    private SocialTopicMapper socialTopicMapper;

    @Override
    public Page<SocialTopicVO> pageTopics(long current, long size, String keyword, Integer status) {
        Page<SocialTopicDO> page = new Page<>(current, size);
        LambdaQueryWrapper<SocialTopicDO> wrapper = new LambdaQueryWrapper<>();
        if (StringUtils.hasText(keyword)) {
            wrapper.like(SocialTopicDO::getTitle, keyword);
        }
        if (status != null) {
            wrapper.eq(SocialTopicDO::getStatus, status);
        }
        wrapper.orderByDesc(SocialTopicDO::getCreatedAt);

        Page<SocialTopicDO> result = socialTopicMapper.selectPage(page, wrapper);

        Page<SocialTopicVO> voPage = new Page<>(result.getCurrent(), result.getSize(), result.getTotal());
        List<SocialTopicVO> voList = result.getRecords().stream()
                .map(this::convertToVO)
                .collect(Collectors.toList());
        voPage.setRecords(voList);
        return voPage;
    }

    @Override
    public SocialTopicVO getTopicDetail(Long id) {
        SocialTopicDO topic = socialTopicMapper.selectById(id);
        if (topic == null) {
            throw new RuntimeException("话题不存在");
        }
        return convertToVO(topic);
    }

    @Override
    public void updateTopicStatus(Long id, Integer status, String adminId) {
        if (status == null || (status != 0 && status != 1)) {
            throw new RuntimeException("status 只能为 0 或 1");
        }
        SocialTopicDO topic = socialTopicMapper.selectById(id);
        if (topic == null) {
            throw new RuntimeException("话题不存在");
        }

        LambdaUpdateWrapper<SocialTopicDO> wrapper = new LambdaUpdateWrapper<>();
        wrapper.eq(SocialTopicDO::getId, id).set(SocialTopicDO::getStatus, status);
        socialTopicMapper.update(null, wrapper);

        log.info("话题状态变更成功: id={}, status={}, adminId={}", id, status, adminId);
    }

    private SocialTopicVO convertToVO(SocialTopicDO topic) {
        SocialTopicVO vo = new SocialTopicVO();
        BeanUtils.copyProperties(topic, vo);
        vo.setStatusDesc(statusDesc(topic.getStatus()));
        return vo;
    }

    /**
     * 状态描述映射：0-下架，1-上架
     */
    static String statusDesc(Integer status) {
        if (status == null) {
            return "未知";
        }
        switch (status) {
            case 0:
                return "下架";
            case 1:
                return "上架";
            default:
                return "未知";
        }
    }
}
