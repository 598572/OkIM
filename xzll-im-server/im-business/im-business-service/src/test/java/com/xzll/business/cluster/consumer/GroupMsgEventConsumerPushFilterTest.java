package com.xzll.business.cluster.consumer;

import cn.hutool.json.JSONUtil;
import com.xzll.business.entity.mysql.ImGroup;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupMapper;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.service.ChatListService;
import com.xzll.business.service.ImGroupMsgRecordService;
import com.xzll.business.service.MobPushService;
import com.xzll.business.service.NotificationSettingsService;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.request.GroupSendMsgAO;
import com.xzll.common.rocketmq.ClusterEvent;
import com.xzll.common.utils.RedissonUtils;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.ArgumentMatchers.anyMap;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.lenient;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.timeout;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * GroupMsgEventConsumer 群推送开关过滤单测（REQ-FIX-010 改动点 4）。
 * 根因：群推送活路径 handleOfflineMembers 收集离线推送别名时
 * 不查 notificationSettings（C2C 活路径已有 isPushAllowed 检查）。
 * 钉死：关闭群推送/免打扰时段的离线成员不进 MobPush 别名，
 * 但 Redis 会话元数据仍照常更新；设置查询异常不阻塞其他成员推送。
 */
@ExtendWith(MockitoExtension.class)
class GroupMsgEventConsumerPushFilterTest {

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

    @Mock
    private NotificationSettingsService notificationSettingsService;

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
        lenient().when(mobPushService.isEnabled()).thenReturn(true);
    }

    private ImGroupMember member(String userId) {
        ImGroupMember m = new ImGroupMember();
        m.setGroupId("9001");
        m.setUserId(userId);
        m.setStatus(1);
        return m;
    }

    private GroupSendMsgAO textMsg() {
        GroupSendMsgAO ao = new GroupSendMsgAO();
        ao.setMsgId("123456789012345");
        ao.setClientMsgId("c-1");
        ao.setGroupId("9001");
        ao.setFromUserId("1001");
        ao.setMsgFormat(1);
        ao.setMsgContent("{}");
        ao.setMsgCreateTime(System.currentTimeMillis());
        ao.setChatId("chat-9001");
        return ao;
    }

    private void consume(GroupSendMsgAO ao) {
        ClusterEvent event = new ClusterEvent();
        event.setClusterEventType(ImConstant.ClusterEventTypeConstant.GROUP_SEND_MSG);
        event.setData(JSONUtil.toJsonStr(ao));
        consumer.handleEvent(ImConstant.TopicConstant.XZLL_GROUPMSG_TOPIC, event);
    }

    @SuppressWarnings({"unchecked", "rawtypes"})
    private List<String> consumedAliases() {
        ArgumentCaptor<List> captor = ArgumentCaptor.forClass(List.class);
        // 推送在线程池异步执行，timeout 等待聚合推送调用发生
        verify(mobPushService, timeout(5000)).pushToAliasesAggregated(
                eq("9001"), captor.capture(), eq("群消息"), anyString(), anyMap());
        return captor.getValue();
    }

    // 关闭群推送的离线成员：不进入推送别名，但会话元数据仍更新
    @Test
    void offlineMemberWithGroupPushDisabled_excludedFromAliases_metadataStillUpdated() {
        when(notificationSettingsService.isPushAllowed("1002", "group")).thenReturn(false);
        when(notificationSettingsService.isPushAllowed("1003", "group")).thenReturn(true);

        consume(textMsg());

        // 会话元数据不因推送开关而丢失（ch08批D(P04)：批量化后断言批量条目）
        org.mockito.ArgumentCaptor<java.util.List<com.xzll.business.service.ChatMetaUpdate>> metaCaptor =
                org.mockito.ArgumentCaptor.forClass(java.util.List.class);
        verify(chatListService).batchUpdateChatListMetadata(metaCaptor.capture());
        assertEquals(2, metaCaptor.getValue().size(), "两个离线成员的元数据都要更新");

        // 别名只含允许推送的 1003
        List<String> aliases = consumedAliases();
        assertFalse(aliases.contains("1002"));
        assertTrue(aliases.contains("1003"));
        assertEquals(1, aliases.size());
    }

    // 全员允许推送：所有离线成员都在别名中（行为与修复前一致）
    @Test
    void offlineMembersWithGroupPushEnabled_allIncludedInAliases() {
        when(notificationSettingsService.isPushAllowed(anyString(), eq("group"))).thenReturn(true);

        consume(textMsg());

        List<String> aliases = consumedAliases();
        assertTrue(aliases.contains("1002"));
        assertTrue(aliases.contains("1003"));
        assertEquals(2, aliases.size());
    }

    // 设置查询异常：该成员跳过推送且不阻塞主流程，元数据仍更新
    @Test
    void settingsQueryThrows_pushSkipped_metadataStillUpdated() {
        when(notificationSettingsService.isPushAllowed(anyString(), eq("group")))
                .thenThrow(new RuntimeException("redis down"));

        consume(textMsg());

        // ch08批D(P04)：批量化后断言批量条目
        org.mockito.ArgumentCaptor<java.util.List<com.xzll.business.service.ChatMetaUpdate>> metaCaptor =
                org.mockito.ArgumentCaptor.forClass(java.util.List.class);
        verify(chatListService).batchUpdateChatListMetadata(metaCaptor.capture());
        assertEquals(2, metaCaptor.getValue().size(), "设置查询异常不影响元数据批量更新");
        // 别名恒空 → 不发起聚合推送
        verify(mobPushService, never()).pushToAliasesAggregated(anyString(), anyList(),
                anyString(), anyString(), anyMap());
    }
}
