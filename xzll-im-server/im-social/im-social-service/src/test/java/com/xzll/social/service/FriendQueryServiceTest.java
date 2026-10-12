package com.xzll.social.service;

import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.pojo.request.FriendListAO;
import com.xzll.common.pojo.response.FriendInfoVO;
import com.xzll.social.client.FriendClient;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.util.ArrayList;
import java.util.List;
import java.util.Set;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 好友查询服务单测（FriendClient 用 mock）：
 * 分页拉全、提前终止、Feign 失败降级为空集合（权限场景 fail-closed）。
 */
@ExtendWith(MockitoExtension.class)
class FriendQueryServiceTest {

    @Mock
    private FriendClient friendClient;

    @InjectMocks
    private FriendQueryService friendQueryService;

    private List<FriendInfoVO> pageOf(int size, int offset) {
        List<FriendInfoVO> list = new ArrayList<>();
        for (int i = 0; i < size; i++) {
            FriendInfoVO vo = new FriendInfoVO();
            vo.setFriendId(String.valueOf(offset + i));
            list.add(vo);
        }
        return list;
    }

    @Test
    void pullAllFriendsAcrossPages() {
        when(friendClient.findFriendList(any())).thenAnswer(inv -> {
            FriendListAO ao = inv.getArgument(0);
            if (ao.getCurrentPage() == 1) {
                return WebBaseResponse.returnResultSuccess(pageOf(100, 0));
            }
            if (ao.getCurrentPage() == 2) {
                return WebBaseResponse.returnResultSuccess(pageOf(30, 100));
            }
            return null;
        });

        Set<String> ids = friendQueryService.getAllFriendIds("100");

        assertEquals(130, ids.size());
        verify(friendClient, times(2)).findFriendList(any());
    }

    @Test
    void stopEarlyWhenPageNotFull() {
        when(friendClient.findFriendList(any()))
                .thenReturn(WebBaseResponse.returnResultSuccess(pageOf(30, 0)));

        Set<String> ids = friendQueryService.getAllFriendIds("100");

        assertEquals(30, ids.size());
        verify(friendClient, times(1)).findFriendList(any());
    }

    @Test
    void emptyFriendList() {
        when(friendClient.findFriendList(any()))
                .thenReturn(WebBaseResponse.returnResultSuccess(List.of()));

        assertTrue(friendQueryService.getAllFriendIds("100").isEmpty());
    }

    @Test
    void feignFailureDegradesToEmpty() {
        // 权限场景默认拒绝：Feign 超时/异常时视为无好友，陌生人一律不可见
        when(friendClient.findFriendList(any())).thenThrow(new RuntimeException("connect timeout"));

        assertTrue(friendQueryService.getAllFriendIds("100").isEmpty());
    }

    @Test
    void errorCodeDegradesToEmpty() {
        when(friendClient.findFriendList(any()))
                .thenReturn(WebBaseResponse.returnResultError("用户未登录或token无效"));

        assertTrue(friendQueryService.getAllFriendIds("100").isEmpty());
    }

    @Test
    void pageLoopCappedAtSafetyLimit() {
        // 每页返回与页码错开的ID，避免 Set 去重干扰计数
        when(friendClient.findFriendList(any())).thenAnswer(inv -> {
            FriendListAO ao = inv.getArgument(0);
            return WebBaseResponse.returnResultSuccess(pageOf(100, (ao.getCurrentPage() - 1) * 100));
        });

        Set<String> ids = friendQueryService.getAllFriendIds("100");

        assertEquals(100 * 100, ids.size());
        verify(friendClient, times(100)).findFriendList(any());
    }
}
