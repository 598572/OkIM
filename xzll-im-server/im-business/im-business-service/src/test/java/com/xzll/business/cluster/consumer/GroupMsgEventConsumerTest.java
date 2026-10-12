package com.xzll.business.cluster.consumer;

import cn.hutool.json.JSONUtil;
import com.xzll.business.entity.mysql.ImGroup;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupMapper;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.service.ChatListService;
import com.xzll.business.service.ImGroupMsgRecordService;
import com.xzll.business.service.MobPushService;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.request.GroupSendMsgAO;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.common.utils.RedissonUtils;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.util.List;
import java.util.Map;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.lenient;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * GroupMsgEventConsumer 单测（feat-call-robustness-quality 任务组6：未读分级）。
 * 设计 D7：CALL_MSG(12) 带 noUnreadUserIds 快照（发起人+已加入成员），
 * 消费侧对名单内离线成员只更新会话元数据（updateLastMessageOnly），不递增未读；
 * 名单外成员照常 updateChatListMetadata（元数据+未读递增）。
 * 回归钉死：普通群消息（非 12）不带该字段时未读递增行为完全不变。
 */
@ExtendWith(MockitoExtension.class)
class GroupMsgEventConsumerTest {

    @Mock
    private ImGroupMsgRecordService imGroupMsgRecordService;

    @Mock
    private ImGroupMapper imGroupMapper;

    @Mock
    private ImGroupMemberMapper imGroupMemberMapper;

    @Mock
    private ChatListService chatListService;

    @Mock
    private MobPushService mobPushService;

    @Mock
    private RedissonUtils redissonUtils;

    @InjectMocks
    private GroupMsgEventConsumer consumer;

    @BeforeEach
    void setUp() {
        // 群存在且正常 + 发送者是群成员（消费端二次校验通过）
        lenient().when(imGroupMapper.selectOne(any())).thenReturn(new ImGroup());
        lenient().when(imGroupMemberMapper.selectOne(any())).thenReturn(new ImGroupMember());
        // 群内 3 名正常成员（含发送者 1001）；全员离线（在线状态查询返回空）
        lenient().when(imGroupMemberMapper.selectList(any())).thenReturn(
                List.of(member("1001"), member("1002"), member("1003")));
        lenient().when(redissonUtils.batchGetHash(anyString(), anyList())).thenReturn(Map.of());
        // ch08批B1审查(P1-7)：三态门控——既有用例验证首插扇出/未读路径，须显式桩 INSERTED
        lenient().when(imGroupMsgRecordService.saveGroupMsg(any()))
            .thenReturn(com.xzll.business.service.C2CSaveResult.INSERTED);
        lenient().when(mobPushService.isEnabled()).thenReturn(false);
    }

    private ImGroupMember member(String userId) {
        ImGroupMember m = new ImGroupMember();
        m.setGroupId("9001");
        m.setUserId(userId);
        m.setStatus(1);
        return m;
    }

    private GroupSendMsgAO ao(int msgFormat, List<String> noUnreadUserIds) {
        GroupSendMsgAO ao = new GroupSendMsgAO();
        ao.setMsgId("123456789012345");
        ao.setClientMsgId("c-1");
        ao.setGroupId("9001");
        ao.setFromUserId("1001");
        ao.setMsgFormat(msgFormat);
        ao.setMsgContent("{}");
        ao.setMsgCreateTime(System.currentTimeMillis());
        ao.setChatId("chat-9001");
        ao.setNoUnreadUserIds(noUnreadUserIds);
        return ao;
    }

    private void consume(GroupSendMsgAO ao) {
        ClusterEvent event = new ClusterEvent();
        event.setClusterEventType(ImConstant.ClusterEventTypeConstant.GROUP_SEND_MSG);
        event.setData(JSONUtil.toJsonStr(ao));
        consumer.handleEvent(ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC, event);
    }

    // ch08批D(P04)：离线成员元数据更新已批量化（单次 RBatch），断言改钉批量调用的条目与 incrUnread 语义

    private com.xzll.business.service.ChatMetaUpdate updateFor(java.util.List<com.xzll.business.service.ChatMetaUpdate> updates, String userId) {
        return updates.stream().filter(u -> u.userId().equals(userId)).findFirst().orElse(null);
    }

    // CALL_MSG(12) + 免递增名单：名单内离线成员只更新元数据，不递增未读（incrUnread=false）
    @Test
    void callMsg_memberInNoUnreadSnapshot_updatesMetadataOnly() {
        consume(ao(12, List.of("1001", "1002")));

        org.mockito.ArgumentCaptor<java.util.List<com.xzll.business.service.ChatMetaUpdate>> captor =
                org.mockito.ArgumentCaptor.forClass(java.util.List.class);
        verify(chatListService).batchUpdateChatListMetadata(captor.capture());
        com.xzll.business.service.ChatMetaUpdate u = updateFor(captor.getValue(), "1002");
        org.junit.jupiter.api.Assertions.assertNotNull(u);
        org.junit.jupiter.api.Assertions.assertFalse(u.incrUnread(), "免递增名单内成员 incrUnread=false");
        verify(chatListService, never()).updateChatListMetadata(org.mockito.ArgumentMatchers.anyString(),
                org.mockito.ArgumentMatchers.anyString(), org.mockito.ArgumentMatchers.anyString(),
                org.mockito.ArgumentMatchers.anyString(), org.mockito.ArgumentMatchers.anyLong());
    }

    // CALL_MSG(12) + 免递增名单：名单外成员（未接听）照常递增未读（incrUnread=true）
    @Test
    void callMsg_memberOutsideSnapshot_incrementsUnread() {
        consume(ao(12, List.of("1001", "1002")));

        org.mockito.ArgumentCaptor<java.util.List<com.xzll.business.service.ChatMetaUpdate>> captor =
                org.mockito.ArgumentCaptor.forClass(java.util.List.class);
        verify(chatListService).batchUpdateChatListMetadata(captor.capture());
        com.xzll.business.service.ChatMetaUpdate u = updateFor(captor.getValue(), "1003");
        org.junit.jupiter.api.Assertions.assertNotNull(u);
        org.junit.jupiter.api.Assertions.assertTrue(u.incrUnread(), "名单外成员 incrUnread=true");
        org.junit.jupiter.api.Assertions.assertEquals("chat-9001", u.chatId());
        org.junit.jupiter.api.Assertions.assertEquals("123456789012345", u.msgId());
    }

    // 回归钉死：普通群消息（非 12、无 noUnreadUserIds）全部离线成员 incrUnread=true
    @Test
    void normalGroupMsg_withoutSnapshot_incrementsUnreadForAll() {
        consume(ao(1, null));

        org.mockito.ArgumentCaptor<java.util.List<com.xzll.business.service.ChatMetaUpdate>> captor =
                org.mockito.ArgumentCaptor.forClass(java.util.List.class);
        verify(chatListService).batchUpdateChatListMetadata(captor.capture());
        org.junit.jupiter.api.Assertions.assertEquals(2, captor.getValue().size(), "两个离线成员都应有元数据更新");
        org.junit.jupiter.api.Assertions.assertTrue(
                captor.getValue().stream().allMatch(com.xzll.business.service.ChatMetaUpdate::incrUnread));
    }
}
