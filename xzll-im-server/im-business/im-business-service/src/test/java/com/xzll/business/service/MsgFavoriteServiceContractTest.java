package com.xzll.business.service;

import com.xzll.business.entity.mysql.ImMsgFavorite;
import com.xzll.business.mapper.ImMsgFavoriteMapper;
import com.xzll.business.service.impl.MsgFavoriteServiceImpl;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.time.LocalDateTime;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.when;

/**
 * feat-message-favorite：收藏列表服务端契约单测。
 * 断言 list 元素是稳定 Map（msgId/fromUserId/toUserId/chatId/msgType/msgContent/groupId/createTime），
 * 不再把 MyBatis 实体直接序列化给客户端。
 */
@ExtendWith(MockitoExtension.class)
class MsgFavoriteServiceContractTest {

    @Mock
    private ImMsgFavoriteMapper msgFavoriteMapper;

    @InjectMocks
    private MsgFavoriteServiceImpl service;

    @Test
    void getFavoriteList_exposesStableContractFields() {
        ImMsgFavorite f = new ImMsgFavorite();
        f.setId(1L);
        f.setUserId("100");
        f.setMsgId("m1");
        f.setFromUserId("100");
        f.setToUserId("200");
        f.setChatId("100-1-100-200");
        f.setMsgType(1);
        f.setMsgContent("hello");
        f.setGroupId(null);
        f.setCreateTime(LocalDateTime.of(2026, 8, 10, 10, 0));
        when(msgFavoriteMapper.selectList(any())).thenReturn(Collections.singletonList(f));

        Map<String, Object> result = service.getFavoriteList("100", null, 50);

        assertFalse((Boolean) result.get("hasMore"));
        @SuppressWarnings("unchecked")
        List<Map<String, Object>> list = (List<Map<String, Object>>) result.get("list");
        assertEquals(1, list.size());
        Map<String, Object> item = list.get(0);
        assertEquals("m1", item.get("msgId"));
        assertEquals("100", item.get("fromUserId"));
        assertEquals("200", item.get("toUserId"));
        assertEquals("100-1-100-200", item.get("chatId"));
        assertEquals(1, item.get("msgType"));
        assertEquals("hello", item.get("msgContent"));
        assertNull(item.get("groupId"));
        assertEquals("2026-08-10T10:00", item.get("createTime"));
    }

    @Test
    void getFavoriteList_hasMore_whenExceedsPageSize() {
        ImMsgFavorite f1 = new ImMsgFavorite();
        f1.setId(2L);
        f1.setUserId("100");
        f1.setMsgId("m2");
        ImMsgFavorite f2 = new ImMsgFavorite();
        f2.setId(1L);
        f2.setUserId("100");
        f2.setMsgId("m1");
        when(msgFavoriteMapper.selectList(any())).thenReturn(Arrays.asList(f1, f2));

        Map<String, Object> result = service.getFavoriteList("100", null, 1);

        assertTrue((Boolean) result.get("hasMore"));
        @SuppressWarnings("unchecked")
        List<Map<String, Object>> list = (List<Map<String, Object>>) result.get("list");
        assertEquals(1, list.size());
        assertEquals(2L, result.get("lastId"));
    }
}
