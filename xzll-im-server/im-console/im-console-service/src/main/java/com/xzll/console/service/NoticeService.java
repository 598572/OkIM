package com.xzll.console.service;

import com.baomidou.mybatisplus.core.metadata.IPage;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.xzll.console.entity.SystemNoticeDO;

/**
 * 系统公告服务
 */
public interface NoticeService {
    IPage<SystemNoticeDO> getPage(Page<SystemNoticeDO> page, Integer status);
    void save(SystemNoticeDO notice);
    void publish(Long id, String adminId);
    void revoke(Long id);

    /**
     * 公告详情
     *
     * @param id 公告ID
     * @return 公告；不存在时抛 RuntimeException("公告不存在")
     */
    SystemNoticeDO getById(Long id);

    /**
     * 更新公告（只更新非空字段）
     *
     * 状态约束：
     * - 草稿(0) → 发布(1)：同步设置 publishTime
     * - 已发布(1)：只允许改 title/content/noticeType，不允许改状态
     * - 已撤回(2)：不允许改状态，只可改标题内容
     *
     * @param id     公告ID
     * @param notice 待更新字段（非空字段才会更新）
     * @param adminId 操作人
     */
    void update(Long id, SystemNoticeDO notice, String adminId);

    /**
     * 物理删除公告
     *
     * @param id 公告ID
     */
    void delete(Long id);
}
