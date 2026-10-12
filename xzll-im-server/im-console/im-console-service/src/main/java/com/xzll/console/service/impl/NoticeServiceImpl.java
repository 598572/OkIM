package com.xzll.console.service.impl;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper;
import com.baomidou.mybatisplus.core.metadata.IPage;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.xzll.console.entity.SystemNoticeDO;
import com.xzll.console.mapper.SystemNoticeMapper;
import com.xzll.console.service.NoticeService;
import cn.hutool.core.util.StrUtil;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/**
 * 系统公告服务实现
 *
 * @author xzll
 */
@Slf4j
@Service
public class NoticeServiceImpl implements NoticeService {

    @Autowired
    private SystemNoticeMapper systemNoticeMapper;

    @Override
    public IPage<SystemNoticeDO> getPage(Page<SystemNoticeDO> page, Integer status) {
        LambdaQueryWrapper<SystemNoticeDO> wrapper = new LambdaQueryWrapper<>();
        if (status != null) {
            wrapper.eq(SystemNoticeDO::getStatus, status);
        }
        wrapper.orderByDesc(SystemNoticeDO::getCreateTime);
        return systemNoticeMapper.selectPage(page, wrapper);
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public void save(SystemNoticeDO notice) {
        // 新增一律为草稿：status 只能经发布/撤回专用接口变更，不信任入参携带的状态
        notice.setStatus(0);
        // notice_id 库端 NOT NULL 且无默认值，服务端统一生成雪花 ID（真环境首跑实锤：缺失即插入失败）
        if (StrUtil.isBlank(notice.getNoticeId())) {
            notice.setNoticeId(com.baomidou.mybatisplus.core.toolkit.IdWorker.getIdStr());
        }
        // 手动设置创建和更新时间，避免 MyBatis-Plus 自动填充不生效的问题
        notice.setCreateTime(java.time.LocalDateTime.now());
        notice.setUpdateTime(java.time.LocalDateTime.now());
        systemNoticeMapper.insert(notice);
        log.info("公告创建成功: title={}, createBy={}", notice.getTitle(), notice.getCreateBy());
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public void publish(Long id, String adminId) {
        SystemNoticeDO notice = systemNoticeMapper.selectById(id);
        if (notice == null) {
            throw new RuntimeException("公告不存在");
        }

        notice.setStatus(1); // 已发布
        notice.setPublishTime(java.time.LocalDateTime.now());
        systemNoticeMapper.updateById(notice);
        log.info("公告发布成功: id={}, title={}, adminId={}", id, notice.getTitle(), adminId);

        // TODO: 这里可以添加推送逻辑，将公告推送给目标用户
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public void revoke(Long id) {
        SystemNoticeDO notice = systemNoticeMapper.selectById(id);
        if (notice == null) {
            throw new RuntimeException("公告不存在");
        }

        notice.setStatus(2); // 已撤回
        systemNoticeMapper.updateById(notice);
        log.info("公告撤回成功: id={}, title={}", id, notice.getTitle());
    }

    @Override
    public SystemNoticeDO getById(Long id) {
        SystemNoticeDO notice = systemNoticeMapper.selectById(id);
        if (notice == null) {
            throw new RuntimeException("公告不存在");
        }
        return notice;
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public void update(Long id, SystemNoticeDO notice, String adminId) {
        if (notice.getStatus() != null) {
            throw new RuntimeException("公告状态请使用发布或撤回接口变更");
        }
        SystemNoticeDO exist = systemNoticeMapper.selectById(id);
        if (exist == null) {
            throw new RuntimeException("公告不存在");
        }

        LambdaUpdateWrapper<SystemNoticeDO> wrapper = new LambdaUpdateWrapper<>();
        wrapper.eq(SystemNoticeDO::getId, id);

        // 只更新非空字段
        if (StrUtil.isNotBlank(notice.getTitle())) {
            wrapper.set(SystemNoticeDO::getTitle, notice.getTitle());
        }
        if (StrUtil.isNotBlank(notice.getContent())) {
            wrapper.set(SystemNoticeDO::getContent, notice.getContent());
        }
        if (notice.getNoticeType() != null) {
            wrapper.set(SystemNoticeDO::getNoticeType, notice.getNoticeType());
        }

        // 手动设置更新时间，避免 MyBatis-Plus 自动填充不生效的问题
        wrapper.set(SystemNoticeDO::getUpdateTime, java.time.LocalDateTime.now());

        systemNoticeMapper.update(null, wrapper);
        log.info("公告更新成功: id={}, title={}, adminId={}", id, notice.getTitle(), adminId);
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public void delete(Long id) {
        SystemNoticeDO notice = systemNoticeMapper.selectById(id);
        if (notice == null) {
            throw new RuntimeException("公告不存在");
        }

        systemNoticeMapper.deleteById(id);
        log.info("公告删除成功: id={}, title={}", id, notice.getTitle());
    }
}
