package com.xzll.business.service.impl;

import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.entity.mongo.ImGroupMemberReadWatermark;
import com.xzll.business.service.ImGroupMsgReadWatermarkService;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.util.Collections;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyLong;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.when;

/**
 * 群历史 convertToMap：断言 replyInfo 以 SDK 契约键（replyMsgId/replyContent/replyFrom/replyFromNickname）
 * 随历史接口返回，接收端 SDK _parseReplyInfoFromJson 才能还原引用摘要。
 */
@ExtendWith(MockitoExtension.class)
class ImGroupMsgRecordHistoryMapTest {

    @Mock
    private ImGroupMsgReadWatermarkService readWatermarkService;

    @InjectMocks
    private ImGroupMsgRecordMongoServiceImpl service;

    @Test
    void convertToMap_includesReplyInfo_whenPresent() {
        ImGroupMsgRecordMongo msg = new ImGroupMsgRecordMongo();
        msg.setId("chat1_m1");
        msg.setChatId("chat1");
        msg.setMsgId("m1");
        msg.setGroupId("g1");
        msg.setFromUserId("1001");
        msg.setMsgFormat(1);
        msg.setMsgCreateTime(1000L);
        msg.setReplyToMsgId("100");
        msg.setReplyToContent("原消息摘要");
        msg.setReplyToUserId("1002");
        msg.setReplyToNickname("张三");

        when(readWatermarkService.countReadFromWatermarks(
                any(), anyLong(), anyString())).thenReturn(0L);

        Map<String, Object> map = service.convertToMap(
                msg, Collections.emptyList(), Collections.emptyMap());

        assertTrue(map.containsKey("replyInfo"));
        @SuppressWarnings("unchecked")
        Map<String, Object> reply = (Map<String, Object>) map.get("replyInfo");
        assertEquals("100", reply.get("replyMsgId"));
        assertEquals("原消息摘要", reply.get("replyContent"));
        assertEquals("1002", reply.get("replyFrom"));
        assertEquals("张三", reply.get("replyFromNickname"));
    }

    @Test
    void convertToMap_omitsReplyInfo_whenAbsent() {
        ImGroupMsgRecordMongo msg = new ImGroupMsgRecordMongo();
        msg.setId("chat1_m2");
        msg.setChatId("chat1");
        msg.setMsgId("m2");
        msg.setGroupId("g1");
        msg.setFromUserId("1001");
        msg.setMsgFormat(1);
        msg.setMsgCreateTime(2000L);

        when(readWatermarkService.countReadFromWatermarks(
                any(), anyLong(), anyString())).thenReturn(0L);

        Map<String, Object> map = service.convertToMap(
                msg, Collections.emptyList(), Collections.emptyMap());

        assertFalse(map.containsKey("replyInfo"));
    }
}
