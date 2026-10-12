package com.xzll.business.service.impl;

import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.repository.ImGroupMsgRecordMongoRepository;
import com.xzll.common.pojo.request.GroupSendMsgAO;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.mongodb.core.MongoTemplate;

import java.util.Arrays;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * fix-group-profile-at 批次C：saveGroupMsg 落库 atUserIds/atAll（spec 要求 Mongo 保存 at 信息）。
 */
@ExtendWith(MockitoExtension.class)
class ImGroupMsgRecordMongoServiceImplSaveTest {

    @Mock
    private ImGroupMsgRecordMongoRepository mongoRepository;

    @Mock
    private MongoTemplate mongoTemplate;

    @InjectMocks
    private ImGroupMsgRecordMongoServiceImpl service;

    @Test
    void saveGroupMsg_persistsAtUserIds_andAtAll() {
        GroupSendMsgAO dto = new GroupSendMsgAO();
        dto.setChatId("chat1");
        dto.setMsgId("m1");
        dto.setGroupId("g1");
        dto.setAtUserIds(Arrays.asList("1002", "1003"));
        dto.setAtAll(true);

        when(mongoTemplate.insert(any(ImGroupMsgRecordMongo.class))).thenReturn(new ImGroupMsgRecordMongo());

        com.xzll.business.service.C2CSaveResult result = service.saveGroupMsg(dto);

        assertTrue(result.isPersisted());
        ArgumentCaptor<ImGroupMsgRecordMongo> captor = ArgumentCaptor.forClass(ImGroupMsgRecordMongo.class);
        verify(mongoTemplate).insert(captor.capture());
        ImGroupMsgRecordMongo saved = captor.getValue();
        assertEquals(Arrays.asList("1002", "1003"), saved.getAtUserIds());
        assertTrue(saved.getAtAll());
    }

    @Test
    void saveGroupMsg_persistsReplyInfo() {
        GroupSendMsgAO dto = new GroupSendMsgAO();
        dto.setChatId("chat1");
        dto.setMsgId("m2");
        dto.setGroupId("g1");
        dto.setReplyToMsgId("100");
        dto.setReplyToContent("原消息摘要");
        dto.setReplyToUserId("1002");
        dto.setReplyToNickname("张三");

        when(mongoTemplate.insert(any(ImGroupMsgRecordMongo.class))).thenReturn(new ImGroupMsgRecordMongo());

        com.xzll.business.service.C2CSaveResult result = service.saveGroupMsg(dto);

        assertTrue(result.isPersisted());
        ArgumentCaptor<ImGroupMsgRecordMongo> captor = ArgumentCaptor.forClass(ImGroupMsgRecordMongo.class);
        verify(mongoTemplate).insert(captor.capture());
        ImGroupMsgRecordMongo saved = captor.getValue();
        assertEquals("100", saved.getReplyToMsgId());
        assertEquals("原消息摘要", saved.getReplyToContent());
        assertEquals("1002", saved.getReplyToUserId());
        assertEquals("张三", saved.getReplyToNickname());
    }
}
