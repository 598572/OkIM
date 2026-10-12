package com.xzll.console.controller;

import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.console.annotation.OperationLog;
import com.xzll.console.dto.TopicStatusDTO;
import com.xzll.console.service.TopicManageService;
import com.xzll.console.vo.SocialTopicVO;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;

/**
 * 话题管理控制器（后台：分页/详情/上下架）
 *
 * @author xzll
 */
@Slf4j
@RestController
@RequestMapping("/api/admin/topic")
@CrossOrigin(origins = "*")
public class TopicManageController {

    @Resource
    private TopicManageService topicManageService;

    /**
     * 分页查询话题列表
     */
    @GetMapping("/page")
    public WebBaseResponse<Page<SocialTopicVO>> page(@RequestParam(defaultValue = "1") long current,
                                                     @RequestParam(defaultValue = "10") long size,
                                                     @RequestParam(required = false) String keyword,
                                                     @RequestParam(required = false) Integer status) {
        try {
            Page<SocialTopicVO> result = topicManageService.pageTopics(current, size, keyword, status);
            return WebBaseResponse.returnResultSuccess(result);
        } catch (Exception e) {
            log.error("分页查询话题失败: keyword={}, status={}", keyword, status, e);
            return WebBaseResponse.returnResultError("分页查询话题失败");
        }
    }

    /**
     * 话题详情
     */
    @GetMapping("/{id}")
    public WebBaseResponse<SocialTopicVO> detail(@PathVariable Long id) {
        try {
            SocialTopicVO topic = topicManageService.getTopicDetail(id);
            return WebBaseResponse.returnResultSuccess(topic);
        } catch (Exception e) {
            log.error("查询话题详情失败: id={}", id, e);
            return WebBaseResponse.returnResultError("查询话题详情失败");
        }
    }

    /**
     * 上架/下架话题
     */
    @PostMapping("/{id}/status")
    @OperationLog(operationType = "TOPIC_STATUS", targetType = "topic", description = "修改话题状态")
    public WebBaseResponse<Void> updateStatus(@PathVariable Long id,
                                              @RequestBody TopicStatusDTO dto,
                                              @RequestHeader("X-Admin-Id") String adminId) {
        try {
            topicManageService.updateTopicStatus(id, dto.getStatus(), adminId);
            return WebBaseResponse.returnResultSuccess();
        } catch (Exception e) {
            log.error("修改话题状态失败: id={}, status={}, adminId={}", id, dto.getStatus(), adminId, e);
            return WebBaseResponse.returnResultError("修改话题状态失败");
        }
    }
}
