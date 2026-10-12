package com.xzll.social.service;

import com.xzll.common.constant.answercode.AnswerCode;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.pojo.request.FriendListAO;
import com.xzll.common.pojo.response.FriendInfoVO;
import com.xzll.social.client.FriendClient;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

/**
 * 好友查询服务：通过 Feign 调 im-business 拉全好友ID。
 *
 * 降级策略（权限场景 fail-closed，默认拒绝）：
 * Feign 超时/异常或返回非成功码时返回空集合——列表只剩本人动态、陌生人一律不可见，
 * 绝不因好友查询失败而放大可见范围。
 */
@Service
@Slf4j
public class FriendQueryService {

    /** 单页拉取上限（im-business 限制 pageSize <= 100） */
    private static final int PAGE_SIZE = 100;

    /** 拉取页数安全上限（100 页 = 1 万好友），防止循环失控 */
    private static final int MAX_PAGES = 100;

    @Resource
    private FriendClient friendClient;

    /**
     * 循环分页拉全当前用户的好友ID集合。
     *
     * @param userId 当前用户ID
     * @return 好友ID集合（失败降级为空集合）
     */
    public Set<String> getAllFriendIds(String userId) {
        Set<String> friendIds = new LinkedHashSet<>();
        try {
            int currentPage = 1;
            while (currentPage <= MAX_PAGES) {
                FriendListAO ao = new FriendListAO();
                ao.setCurrentPage(currentPage);
                ao.setPageSize(PAGE_SIZE);
                WebBaseResponse<List<FriendInfoVO>> response = friendClient.findFriendList(ao);
                List<FriendInfoVO> page = extractData(response);
                if (page == null || page.isEmpty()) {
                    break;
                }
                for (FriendInfoVO friend : page) {
                    if (friend != null && friend.getFriendId() != null) {
                        friendIds.add(friend.getFriendId());
                    }
                }
                // 不足一页说明已拉完，提前终止
                if (page.size() < PAGE_SIZE) {
                    break;
                }
                currentPage++;
            }
            log.info("查询好友列表成功_userId: {}, 好友数: {}", userId, friendIds.size());
        } catch (Exception e) {
            // 权限场景默认拒绝：好友查询失败视为无好友（仅本人动态可见 / 陌生人不可见）
            log.error("查询好友列表失败，降级为空好友集合_userId: {}", userId, e);
            return new LinkedHashSet<>();
        }
        return friendIds;
    }

    private List<FriendInfoVO> extractData(WebBaseResponse<List<FriendInfoVO>> response) {
        if (response == null || response.getCode() != AnswerCode.SUCCESS.getCode()) {
            log.warn("好友列表接口返回非成功码: {}", response == null ? "null" : response.getCode());
            return null;
        }
        return response.getData();
    }
}
