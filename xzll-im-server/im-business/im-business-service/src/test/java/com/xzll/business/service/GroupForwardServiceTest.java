package com.xzll.business.service;

import cn.hutool.json.JSONObject;
import cn.hutool.json.JSONUtil;
import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.business.dto.request.MergeForwardRequest;
import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.business.repository.ImC2CMsgRecordMongoRepository;
import com.xzll.business.repository.ImGroupMsgRecordMongoRepository;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.entity.ImUserDO;
import com.xzll.common.pojo.request.GroupSendMsgAO;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.common.util.msgId.SnowflakeIdService;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Optional;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 群聊转发 GroupForwardService 单测：
 * - 逐条转发：C2C/群聊源 → 群聊目标，走 GROUP_SEND_MSG(100) MQ 通路（非直接写库）。
 * - 合并转发：C2C/群聊源会话 → 群聊目标，msgFormat=11 + 客户端合并消息 content 契约。
 * - 越权：非目标群成员 / 非源会话参与者 / 源消息不存在均拒绝。
 */
@ExtendWith(MockitoExtension.class)
class GroupForwardServiceTest {

    private static final String FORWARDER_ID = "100";
    private static final String TARGET_GROUP_ID = "g1";
    private static final String TARGET_CHAT_ID = "100-2-g1";

    @Mock
    private ImC2CMsgRecordMongoRepository c2cRepository;

    @Mock
    private ImGroupMsgRecordMongoRepository groupRepository;

    @Mock
    private GroupMemberService groupMemberService;

    @Mock
    private RocketMqProducerWrap rocketMqProducerWrap;

    @Mock
    private SnowflakeIdService snowflakeIdService;

    @Mock
    private ImUserMapper imUserMapper;

    @InjectMocks
    private GroupForwardService service;

    @Test
    void forwardToGroup_c2cSource_publishesGroupSendEvent() {
        ImC2CMsgRecordMongo source = new ImC2CMsgRecordMongo();
        source.setMsgId("111");
        source.setChatId("100-1-100-150");
        source.setFromUserId("150");
        source.setMsgContent("hello-group");
        source.setMsgFormat(1);
        source.setMsgCreateTime(1000L);
        when(c2cRepository.findByMsgId("111")).thenReturn(Optional.of(source));
        when(groupMemberService.selectGroupIdsByUserId(FORWARDER_ID))
                .thenReturn(Collections.singletonList(TARGET_GROUP_ID));
        when(snowflakeIdService.generateSimpleMessageId()).thenReturn("999");
        when(rocketMqProducerWrap.sendClusterEvent(anyString(), any(ClusterEvent.class), anyString()))
                .thenReturn(true);

        String newMsgId = service.forwardToGroup("111", TARGET_CHAT_ID, FORWARDER_ID);

        assertEquals("999", newMsgId);
        ArgumentCaptor<ClusterEvent> captor = ArgumentCaptor.forClass(ClusterEvent.class);
        verify(rocketMqProducerWrap).sendClusterEvent(
                eq(ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC), captor.capture(), eq(TARGET_CHAT_ID));
        assertEquals(ImConstant.ClusterEventTypeConstant.GROUP_SEND_MSG, captor.getValue().getClusterEventType());

        GroupSendMsgAO ao = JSONUtil.toBean(captor.getValue().getData(), GroupSendMsgAO.class);
        assertEquals(FORWARDER_ID, ao.getFromUserId());
        assertEquals(TARGET_GROUP_ID, ao.getGroupId());
        assertEquals(TARGET_CHAT_ID, ao.getChatId());
        assertEquals("hello-group", ao.getMsgContent());
        assertEquals(1, ao.getMsgFormat());
    }

    @Test
    void forwardToGroup_groupSource_publishesGroupSendEvent() {
        ImGroupMsgRecordMongo source = new ImGroupMsgRecordMongo();
        source.setMsgId("222");
        source.setChatId("100-2-g0");
        source.setGroupId("g0");
        source.setFromUserId("150");
        source.setMsgContent("hi");
        source.setMsgFormat(1);
        when(c2cRepository.findByMsgId("222")).thenReturn(Optional.empty());
        when(groupRepository.findByMsgId("222")).thenReturn(Optional.of(source));
        when(groupMemberService.selectGroupIdsByUserId(FORWARDER_ID))
                .thenReturn(Arrays.asList("g0", TARGET_GROUP_ID));
        when(snowflakeIdService.generateSimpleMessageId()).thenReturn("998");
        when(rocketMqProducerWrap.sendClusterEvent(anyString(), any(ClusterEvent.class), anyString()))
                .thenReturn(true);

        service.forwardToGroup("222", TARGET_CHAT_ID, FORWARDER_ID);

        ArgumentCaptor<ClusterEvent> captor = ArgumentCaptor.forClass(ClusterEvent.class);
        verify(rocketMqProducerWrap).sendClusterEvent(
                eq(ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC), captor.capture(), eq(TARGET_CHAT_ID));
        GroupSendMsgAO ao = JSONUtil.toBean(captor.getValue().getData(), GroupSendMsgAO.class);
        assertEquals("hi", ao.getMsgContent());
        assertEquals(TARGET_GROUP_ID, ao.getGroupId());
    }

    @Test
    void forwardToGroup_notTargetMember_throws() {
        when(groupMemberService.selectGroupIdsByUserId(FORWARDER_ID))
                .thenReturn(Collections.singletonList("other"));

        assertThrows(IllegalArgumentException.class,
                () -> service.forwardToGroup("111", TARGET_CHAT_ID, FORWARDER_ID));

        verify(c2cRepository, never()).findByMsgId(anyString());
        verify(rocketMqProducerWrap, never()).sendClusterEvent(anyString(), any(ClusterEvent.class), anyString());
    }

    @Test
    void forwardToGroup_sourceNotFound_throws() {
        when(groupMemberService.selectGroupIdsByUserId(FORWARDER_ID))
                .thenReturn(Collections.singletonList(TARGET_GROUP_ID));
        when(c2cRepository.findByMsgId("111")).thenReturn(Optional.empty());
        when(groupRepository.findByMsgId("111")).thenReturn(Optional.empty());

        assertThrows(IllegalArgumentException.class,
                () -> service.forwardToGroup("111", TARGET_CHAT_ID, FORWARDER_ID));

        verify(rocketMqProducerWrap, never()).sendClusterEvent(anyString(), any(ClusterEvent.class), anyString());
    }

    @Test
    void forwardToGroup_c2cSourceNotParticipant_throws() {
        ImC2CMsgRecordMongo source = new ImC2CMsgRecordMongo();
        source.setMsgId("333");
        source.setChatId("100-1-150-160");
        when(c2cRepository.findByMsgId("333")).thenReturn(Optional.of(source));
        when(groupMemberService.selectGroupIdsByUserId(FORWARDER_ID))
                .thenReturn(Collections.singletonList(TARGET_GROUP_ID));

        IllegalArgumentException ex = assertThrows(IllegalArgumentException.class,
                () -> service.forwardToGroup("333", TARGET_CHAT_ID, FORWARDER_ID));
        assertTrue(ex.getMessage().contains("源会话"), "应拒绝非源会话参与者的转发");
    }

    @Test
    void mergeForwardToGroup_groupSource_publishesMergeMessage() {
        ImGroupMsgRecordMongo m1 = groupSource("msg-1", "150", "你好", 1, 1000L);
        ImGroupMsgRecordMongo m2 = groupSource("msg-2", "100", "在的", 1, 2000L);
        when(groupRepository.findByChatIdAndMsgIdIn("100-2-g0", Arrays.asList("1", "2")))
                .thenReturn(Arrays.asList(m1, m2));
        when(groupMemberService.selectGroupIdsByUserId(FORWARDER_ID))
                .thenReturn(Arrays.asList("g0", TARGET_GROUP_ID));

        ImUserDO u1 = new ImUserDO();
        u1.setUserId("150");
        u1.setUserFullName("李四");
        ImUserDO u2 = new ImUserDO();
        u2.setUserId("100");
        u2.setUserFullName("张三");
        when(imUserMapper.selectList(any())).thenReturn(Arrays.asList(u1, u2));
        when(snowflakeIdService.generateSimpleMessageId()).thenReturn("888");
        when(rocketMqProducerWrap.sendClusterEvent(anyString(), any(ClusterEvent.class), anyString()))
                .thenReturn(true);

        MergeForwardRequest req = new MergeForwardRequest();
        req.setSourceChatId("100-2-g0");
        req.setTargetChatId(TARGET_CHAT_ID);
        req.setMsgIds(Arrays.asList(1L, 2L));
        req.setUserId(FORWARDER_ID);

        String newMsgId = service.mergeForwardToGroup(req);

        assertEquals("888", newMsgId);
        ArgumentCaptor<ClusterEvent> captor = ArgumentCaptor.forClass(ClusterEvent.class);
        verify(rocketMqProducerWrap).sendClusterEvent(
                eq(ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC), captor.capture(), eq(TARGET_CHAT_ID));
        GroupSendMsgAO ao = JSONUtil.toBean(captor.getValue().getData(), GroupSendMsgAO.class);
        assertEquals(11, ao.getMsgFormat());
        JSONObject content = JSONUtil.parseObj(ao.getMsgContent());
        assertEquals(2, content.getInt("msgCount", 0));
        assertEquals("100-2-g0", content.getStr("sourceChatId"));
        assertEquals("李四", content.getJSONArray("messages").getJSONObject(0).getStr("nickname"));
        assertNotNull(content.getJSONArray("messages").getJSONObject(0).getStr("content"));
    }

    @Test
    void mergeForwardToGroup_c2cSource_publishesMergeMessage() {
        ImC2CMsgRecordMongo m1 = new ImC2CMsgRecordMongo();
        m1.setMsgId("msg-1");
        m1.setChatId("100-1-100-150");
        m1.setFromUserId("150");
        m1.setMsgContent("你好");
        m1.setMsgFormat(1);
        m1.setMsgCreateTime(1000L);
        when(c2cRepository.findByChatIdAndMsgIdIn("100-1-100-150", Collections.singletonList("1")))
                .thenReturn(Collections.singletonList(m1));
        when(groupMemberService.selectGroupIdsByUserId(FORWARDER_ID))
                .thenReturn(Collections.singletonList(TARGET_GROUP_ID));
        when(imUserMapper.selectList(any())).thenReturn(Collections.emptyList());
        when(snowflakeIdService.generateSimpleMessageId()).thenReturn("887");
        when(rocketMqProducerWrap.sendClusterEvent(anyString(), any(ClusterEvent.class), anyString()))
                .thenReturn(true);

        MergeForwardRequest req = new MergeForwardRequest();
        req.setSourceChatId("100-1-100-150");
        req.setTargetChatId(TARGET_CHAT_ID);
        req.setMsgIds(Collections.singletonList(1L));
        req.setUserId(FORWARDER_ID);

        service.mergeForwardToGroup(req);

        ArgumentCaptor<ClusterEvent> captor = ArgumentCaptor.forClass(ClusterEvent.class);
        verify(rocketMqProducerWrap).sendClusterEvent(
                eq(ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC), captor.capture(), eq(TARGET_CHAT_ID));
        GroupSendMsgAO ao = JSONUtil.toBean(captor.getValue().getData(), GroupSendMsgAO.class);
        assertEquals(11, ao.getMsgFormat());
        assertEquals("150", JSONUtil.parseObj(ao.getMsgContent())
                .getJSONArray("messages").getJSONObject(0).getStr("nickname"));
    }

    @Test
    void mergeForwardToGroup_notTargetMember_throws() {
        when(groupMemberService.selectGroupIdsByUserId(FORWARDER_ID))
                .thenReturn(Collections.singletonList("other"));

        MergeForwardRequest req = new MergeForwardRequest();
        req.setSourceChatId("100-1-100-150");
        req.setTargetChatId(TARGET_CHAT_ID);
        req.setMsgIds(Collections.singletonList(1L));
        req.setUserId(FORWARDER_ID);

        assertThrows(IllegalArgumentException.class, () -> service.mergeForwardToGroup(req));

        verify(c2cRepository, never()).findByChatIdAndMsgIdIn(anyString(), anyList());
        verify(rocketMqProducerWrap, never()).sendClusterEvent(anyString(), any(ClusterEvent.class), anyString());
    }

    @Test
    void mergeForwardToGroup_sourceMessagesNotFound_throws() {
        when(groupMemberService.selectGroupIdsByUserId(FORWARDER_ID))
                .thenReturn(Collections.singletonList(TARGET_GROUP_ID));
        when(c2cRepository.findByChatIdAndMsgIdIn("100-1-100-150", Collections.singletonList("999")))
                .thenReturn(Collections.emptyList());

        MergeForwardRequest req = new MergeForwardRequest();
        req.setSourceChatId("100-1-100-150");
        req.setTargetChatId(TARGET_CHAT_ID);
        req.setMsgIds(Collections.singletonList(999L));
        req.setUserId(FORWARDER_ID);

        assertThrows(IllegalArgumentException.class, () -> service.mergeForwardToGroup(req));

        verify(rocketMqProducerWrap, never()).sendClusterEvent(anyString(), any(ClusterEvent.class), anyString());
    }

    private static ImGroupMsgRecordMongo groupSource(String msgId, String fromUserId,
                                                      String content, int format, Long createTime) {
        ImGroupMsgRecordMongo m = new ImGroupMsgRecordMongo();
        m.setMsgId(msgId);
        m.setChatId("100-2-g0");
        m.setGroupId("g0");
        m.setFromUserId(fromUserId);
        m.setMsgContent(content);
        m.setMsgFormat(format);
        m.setMsgCreateTime(createTime);
        return m;
    }
}
