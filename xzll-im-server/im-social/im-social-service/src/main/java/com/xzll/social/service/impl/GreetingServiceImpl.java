package com.xzll.social.service.impl;

import cn.hutool.json.JSONUtil;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.baomidou.mybatisplus.extension.service.impl.ServiceImpl;
import com.xzll.common.pojo.entity.ImUserDO;
import com.xzll.social.entity.mysql.SocialGreeting;
import com.xzll.social.mapper.ImUserMapper;
import com.xzll.social.mapper.SocialGreetingMapper;
import com.xzll.social.service.GreetingService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;

/**
 * @Author: hzz
 * @Date: 2026/3/28
 * @Description: 搭讪服务实现
 */
@Service
@Slf4j
public class GreetingServiceImpl extends ServiceImpl<SocialGreetingMapper, SocialGreeting> implements GreetingService {

    @Resource
    private SocialGreetingMapper socialGreetingMapper;

    @Resource
    private ImUserMapper imUserMapper;

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean sendGreeting(SocialGreeting greeting) {
        log.info("发送搭讪_入参: {}", JSONUtil.toJsonStr(greeting));
        try {
            greeting.setId(null);
            greeting.setStatus(0); // 0-待处理
            int result = socialGreetingMapper.insert(greeting);
            log.info("发送搭讪_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("发送搭讪失败", e);
            return false;
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean acceptGreeting(String greetingId, String userId) {
        log.info("接受搭讪_greetingId: {}, userId: {}", greetingId, userId);
        try {
            SocialGreeting greeting = socialGreetingMapper.selectById(Long.parseLong(greetingId));
            if (greeting == null) {
                log.warn("搭讪记录不存在: {}", greetingId);
                return false;
            }
            greeting.setStatus(1); // 1-已接受
            int result = socialGreetingMapper.updateById(greeting);
            log.info("接受搭讪_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("接受搭讪失败", e);
            return false;
        }
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean ignoreGreeting(String greetingId, String userId) {
        log.info("忽略搭讪_greetingId: {}, userId: {}", greetingId, userId);
        try {
            SocialGreeting greeting = socialGreetingMapper.selectById(Long.parseLong(greetingId));
            if (greeting == null) {
                log.warn("搭讪记录不存在: {}", greetingId);
                return false;
            }
            greeting.setStatus(2); // 2-已忽略
            int result = socialGreetingMapper.updateById(greeting);
            log.info("忽略搭讪_结果: {}", result > 0);
            return result > 0;
        } catch (Exception e) {
            log.error("忽略搭讪失败", e);
            return false;
        }
    }

    @Override
    public List<SocialGreeting> getReceivedGreetings(String userId, int currentPage, int pageSize) {
        log.info("查询收到的搭讪列表_userId: {}, currentPage: {}, pageSize: {}", userId, currentPage, pageSize);
        try {
            LambdaQueryWrapper<SocialGreeting> wrapper = Wrappers.lambdaQuery(SocialGreeting.class)
                    .eq(SocialGreeting::getToUserId, Long.parseLong(userId))
                    .orderByDesc(SocialGreeting::getCreatedAt);
            Page<SocialGreeting> page = new Page<>(currentPage, pageSize);
            List<SocialGreeting> records = socialGreetingMapper.selectPage(page, wrapper).getRecords();
            // PP-071：补对方昵称/头像——否则客户端拿到裸实体，招呼列表只有内容、
            // 看不到是谁打的招呼，用户只能盲选接受/拒绝。
            fillCounterpartProfile(records, true);
            return records;
        } catch (Exception e) {
            log.error("查询收到的搭讪列表失败", e);
            return List.of();
        }
    }

    /**
     * 批量填充招呼的「对方」昵称与头像（PP-071）。
     *
     * @param useFromUserId true=填发送者（收到的招呼）；false=填接收者（发出的招呼）
     */
    private void fillCounterpartProfile(List<SocialGreeting> greetings, boolean useFromUserId) {
        if (greetings == null || greetings.isEmpty()) {
            return;
        }
        try {
            List<String> otherIds = greetings.stream()
                    .map(g -> String.valueOf(useFromUserId ? g.getFromUserId() : g.getToUserId()))
                    .filter(id -> id != null && !"null".equals(id))
                    .distinct()
                    .collect(Collectors.toList());
            if (otherIds.isEmpty()) {
                return;
            }
            List<ImUserDO> userDos = imUserMapper.selectList(
                    Wrappers.lambdaQuery(ImUserDO.class).in(ImUserDO::getUserId, otherIds));
            Map<String, ImUserDO> userMap = userDos.stream()
                    .collect(Collectors.toMap(ImUserDO::getUserId, u -> u, (a, b) -> a));
            for (SocialGreeting greeting : greetings) {
                Long otherId = useFromUserId ? greeting.getFromUserId() : greeting.getToUserId();
                ImUserDO imUser = userMap.get(String.valueOf(otherId));
                if (imUser == null) {
                    continue;
                }
                greeting.setNickname(StringUtils.hasText(imUser.getUserFullName())
                        ? imUser.getUserFullName()
                        : imUser.getUserName());
                greeting.setAvatar(imUser.getHeadImage());
            }
        } catch (Exception e) {
            // 补全失败不影响招呼列表本身（日志留痕，客户端有占位兜底）
            log.error("填充招呼对方信息失败", e);
        }
    }

    @Override
    public List<SocialGreeting> getSentGreetings(String userId, int currentPage, int pageSize) {
        log.info("查询发出的搭讪列表_userId: {}, currentPage: {}, pageSize: {}", userId, currentPage, pageSize);
        try {
            LambdaQueryWrapper<SocialGreeting> wrapper = Wrappers.lambdaQuery(SocialGreeting.class)
                    .eq(SocialGreeting::getFromUserId, Long.parseLong(userId))
                    .orderByDesc(SocialGreeting::getCreatedAt);
            Page<SocialGreeting> page = new Page<>(currentPage, pageSize);
            List<SocialGreeting> records = socialGreetingMapper.selectPage(page, wrapper).getRecords();
            // PP-071：发出的招呼同样要显示「打给谁」——填接收者信息
            fillCounterpartProfile(records, false);
            return records;
        } catch (Exception e) {
            log.error("查询发出的搭讪列表失败", e);
            return List.of();
        }
    }
}
