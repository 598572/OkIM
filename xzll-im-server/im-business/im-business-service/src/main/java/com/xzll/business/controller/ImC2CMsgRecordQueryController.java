package com.xzll.business.controller;

import com.xzll.business.entity.es.ImC2CMsgRecordES;
import com.xzll.business.service.MessageQueryRouter;
import com.xzll.common.util.ChatIdUtils;
import com.xzll.common.util.UserContextUtils;
import lombok.extern.slf4j.Slf4j;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.PageImpl;
import org.springframework.data.domain.PageRequest;
import org.springframework.web.bind.annotation.*;

import java.util.Collections;

/**
 * @Author: hzz
 * @Date: 2024/12/20
 * @Description: 单聊消息查询控制器（支持智能路由）
 *
 * 路由策略：
 * - 有chatId：走MongoDB（分片键，性能最优）
 * - 无chatId + ES开启：走ES（避免MongoDB跨分片查询）
 * - 无chatId + ES关闭：走MongoDB（兜底）
 *
 * SEC-11 归属校验（CWE-639）：所有查询限定"当前用户为会话参与方"——
 * chatId 类端点做准入判定（ChatIdUtils 解析参与方）；无界搜索类端点把参与者
 * OR 谓词下推进查询条件（非内存过滤，分页不可绕过）。非参与方一律空结果，
 * 不区分"无数据"与"无权限"（防存在性探测）。
 */
@RestController
@RequestMapping("/api/c2c/msg")
@CrossOrigin
@Slf4j
public class ImC2CMsgRecordQueryController {

    private final MessageQueryRouter queryRouter;

    public ImC2CMsgRecordQueryController(MessageQueryRouter queryRouter) {
        this.queryRouter = queryRouter;
    }

    /**
     * SEC-11: 取当前登录用户；缺失（直连无 X-User-Id 头）返回 null，由守卫 fail-closed
     */
    private String currentUserIdOrNull() {
        return UserContextUtils.getCurrentUserId();
    }

    /**
     * SEC-11: 准入判定失败时返回空页（与既有裸 Page 契约一致）
     */
    private <T> Page<T> emptyPageForbidden(int page, int size) {
        return new PageImpl<>(Collections.emptyList(), PageRequest.of(Math.max(page, 0), Math.max(size, 1)), 0);
    }

    /**
     * 根据会话ID查询消息（有chatId，直接走MongoDB）
     */
    @GetMapping("/chat/{chatId}")
    public Page<ImC2CMsgRecordES> findByChatId(
            @PathVariable String chatId,
            @RequestParam(defaultValue = "0") int page,
            @RequestParam(defaultValue = "20") int size) {

        String currentUserId = currentUserIdOrNull();
        if (currentUserId == null || !ChatIdUtils.isUserAuthorizedForChat(currentUserId, chatId)) {
            log.warn("【SEC-11】非会话参与方查询被拒，chatId: {}", chatId);
            return emptyPageForbidden(page, size);
        }

        log.info("【API调用】根据会话ID查询消息，chatId: {}, page: {}, size: {}", chatId, page, size);
        return queryRouter.findByChatId(chatId, page, size);
    }

    /**
     * 根据发送者ID查询消息（无chatId，智能路由）
     */
    @GetMapping("/from/{fromUserId}")
    public Page<ImC2CMsgRecordES> findByFromUserId(
            @PathVariable String fromUserId,
            @RequestParam(defaultValue = "0") int page,
            @RequestParam(defaultValue = "20") int size) {

        String currentUserId = currentUserIdOrNull();
        if (currentUserId == null || !currentUserId.equals(fromUserId)) {
            log.warn("【SEC-11】from 查询仅限本人，请求者: {}, 目标: {}", currentUserId, fromUserId);
            return emptyPageForbidden(page, size);
        }

        log.info("【API调用】根据发送者ID查询消息，fromUserId: {}, page: {}, size: {}", fromUserId, page, size);
        return queryRouter.findByFromUserId(fromUserId, page, size);
    }

    /**
     * 根据接收者ID查询消息（无chatId，智能路由）
     */
    @GetMapping("/to/{toUserId}")
    public Page<ImC2CMsgRecordES> findByToUserId(
            @PathVariable String toUserId,
            @RequestParam(defaultValue = "0") int page,
            @RequestParam(defaultValue = "20") int size) {

        String currentUserId = currentUserIdOrNull();
        if (currentUserId == null || !currentUserId.equals(toUserId)) {
            log.warn("【SEC-11】to 查询仅限本人，请求者: {}, 目标: {}", currentUserId, toUserId);
            return emptyPageForbidden(page, size);
        }

        log.info("【API调用】根据接收者ID查询消息，toUserId: {}, page: {}, size: {}", toUserId, page, size);
        return queryRouter.findByToUserId(toUserId, page, size);
    }

    /**
     * 根据消息内容搜索（无chatId，智能路由）
     */
    @GetMapping("/search/content")
    public Page<ImC2CMsgRecordES> searchByContent(
            @RequestParam String content,
            @RequestParam(defaultValue = "0") int page,
            @RequestParam(defaultValue = "20") int size) {

        String currentUserId = currentUserIdOrNull();
        if (currentUserId == null) {
            log.warn("【SEC-11】未登录内容搜索被拒");
            return emptyPageForbidden(page, size);
        }

        log.info("【API调用】根据消息内容搜索（限定本人参与会话），content: {}, page: {}, size: {}", content, page, size);
        // SEC-11: 参与者 OR 谓词下推查询层（fromUserId=me OR toUserId=me）
        return queryRouter.searchByContent(content, currentUserId, page, size);
    }

    /**
     * 根据会话ID和内容搜索（有chatId，直接走MongoDB）
     */
    @GetMapping("/search/chat-content")
    public Page<ImC2CMsgRecordES> searchByChatIdAndContent(
            @RequestParam String chatId,
            @RequestParam String content,
            @RequestParam(defaultValue = "0") int page,
            @RequestParam(defaultValue = "20") int size) {

        String currentUserId = currentUserIdOrNull();
        if (currentUserId == null || !ChatIdUtils.isUserAuthorizedForChat(currentUserId, chatId)) {
            log.warn("【SEC-11】非会话参与方内容搜索被拒，chatId: {}", chatId);
            return emptyPageForbidden(page, size);
        }

        log.info("【API调用】根据会话ID和内容搜索，chatId: {}, content: {}, page: {}, size: {}",
            chatId, content, page, size);
        return queryRouter.searchByChatIdAndContent(chatId, content, page, size);
    }

    /**
     * 根据时间范围查询（有chatId，直接走MongoDB）
     */
    @GetMapping("/search/time-range")
    public Page<ImC2CMsgRecordES> findByTimeRange(
            @RequestParam String chatId,
            @RequestParam(required = false) Long startTime,
            @RequestParam(required = false) Long endTime,
            @RequestParam(defaultValue = "0") int page,
            @RequestParam(defaultValue = "20") int size) {

        String currentUserId = currentUserIdOrNull();
        if (currentUserId == null || !ChatIdUtils.isUserAuthorizedForChat(currentUserId, chatId)) {
            log.warn("【SEC-11】非会话参与方时间范围查询被拒，chatId: {}", chatId);
            return emptyPageForbidden(page, size);
        }

        log.info("【API调用】根据时间范围查询，chatId: {}, startTime: {}, endTime: {}, page: {}, size: {}",
            chatId, startTime, endTime, page, size);
        return queryRouter.findByTimeRange(chatId, startTime, endTime, page, size);
    }

    /**
     * 根据消息状态查询（有chatId，直接走MongoDB）
     */
    @GetMapping("/search/status")
    public Page<ImC2CMsgRecordES> findByMsgStatus(
            @RequestParam String chatId,
            @RequestParam Integer msgStatus,
            @RequestParam(defaultValue = "0") int page,
            @RequestParam(defaultValue = "20") int size) {

        String currentUserId = currentUserIdOrNull();
        if (currentUserId == null || !ChatIdUtils.isUserAuthorizedForChat(currentUserId, chatId)) {
            log.warn("【SEC-11】非会话参与方状态查询被拒，chatId: {}", chatId);
            return emptyPageForbidden(page, size);
        }

        log.info("【API调用】根据消息状态查询，chatId: {}, msgStatus: {}, page: {}, size: {}",
            chatId, msgStatus, page, size);
        return queryRouter.findByMsgStatus(chatId, msgStatus, page, size);
    }

    /**
     * 复合查询（智能路由）
     */
    @PostMapping("/search/complex")
    public Page<ImC2CMsgRecordES> complexSearch(
            @RequestParam(required = false) String chatId,
            @RequestParam(required = false) String fromUserId,
            @RequestParam(required = false) String toUserId,
            @RequestParam(required = false) String content,
            @RequestParam(required = false) Integer msgStatus,
            @RequestParam(required = false) Long startTime,
            @RequestParam(required = false) Long endTime,
            @RequestParam(defaultValue = "0") int page,
            @RequestParam(defaultValue = "20") int size) {

        String currentUserId = currentUserIdOrNull();
        // SEC-11: 带 chatId 时做参与方准入；不带 chatId 的无界复合查询也必须限定参与者谓词
        if (currentUserId == null || (chatId != null && !ChatIdUtils.isUserAuthorizedForChat(currentUserId, chatId))) {
            log.warn("【SEC-11】复合查询被拒，chatId: {}, 请求者: {}", chatId, currentUserId);
            return emptyPageForbidden(page, size);
        }

        log.info("【API调用】复合查询（限定本人参与会话），chatId: {}, fromUserId: {}, toUserId: {}, content: {}, msgStatus: {}, startTime: {}, endTime: {}, page: {}, size: {}",
            chatId, fromUserId, toUserId, content, msgStatus, startTime, endTime, page, size);
        // SEC-11: 参与者 OR 谓词下推查询层
        return queryRouter.complexSearch(chatId, fromUserId, toUserId, content, msgStatus, startTime, endTime,
                currentUserId, page, size);
    }

    /**
     * 获取当前数据源配置
     * SEC-11 取舍：本端点无对象参数、仅返回数据源类型枚举字符串（MongoDB/ES），不含任何
     * 用户数据/敏感配置，不构成对象级越权面——保留原契约不做收敛。
     */
    @GetMapping("/datasource")
    public String getCurrentDataSource() {
        String dataSource = queryRouter.getCurrentDataSource();
        log.info("【API调用】获取当前数据源，dataSource: {}", dataSource);
        return "当前数据源: " + dataSource;
    }
}
