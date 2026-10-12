package com.xzll.business.service;

import cn.hutool.json.JSONObject;
import cn.hutool.json.JSONUtil;
import com.xzll.business.dto.request.MergeForwardRequest;
import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.handler.c2c.C2CSendMsgHandler;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.business.repository.ImC2CMsgRecordMongoRepository;
import com.xzll.business.repository.ImGroupMsgRecordMongoRepository;
import com.xzll.common.pojo.entity.ImUserDO;
import com.xzll.common.pojo.request.C2CSendMsgAO;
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

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoMoreInteractions;
import static org.mockito.Mockito.when;

/**
 * MergeForwardService 单测
 *
 * 修复 fix-chat-write-feedback §1.4 的回归测试：
 * - content 结构对齐客户端契约（{title, msgCount, messages:[{nickname,content,...}]}）
 * - 走完整推送链路（C2CSendMsgHandler.sendC2CMsgDeal），不再只 mongoTemplate.insert
 * - 越权校验：转发者必须是 source/target 的参与者
 *
 * 对照参考：MessageForwardServiceTest（同款 sendC2CMsgDeal + 越权校验模式）
 */
@ExtendWith(MockitoExtension.class)
class MergeForwardServiceTest {

    private static final String SOURCE_CHAT_ID = "100-1-100-150";  // 参与者: 100, 150
    private static final String TARGET_CHAT_ID = "100-1-100-200";  // 参与者: 100, 200
    private static final String FORWARDER_ID = "100";              // 同时在两个会话里

    @Mock
    private ImC2CMsgRecordMongoRepository mongoRepository;

    @Mock
    private ImGroupMsgRecordMongoRepository groupRepository;

    @Mock
    private GroupMemberService groupMemberService;

    @Mock
    private ImUserMapper imUserMapper;

    @Mock
    private SnowflakeIdService snowflakeIdService;

    @Mock
    private C2CSendMsgHandler c2CSendMsgHandler;

    @Mock
    private C2CMsgOnlinePushHelper onlinePushHelper;

    @Mock
    private UserProfileService userProfileService;

    @InjectMocks
    private MergeForwardService service;

    /**
     * 主流程：content 契约对齐 + 走 sendC2CMsgDeal（不是 mongoTemplate.insert）
     */
    @Test
    void mergeForward_success_contentContractAndRoutesToSendHandler() {
        // Arrange: 2 条源消息（fromUserId 分别是 150 和 100）
        ImC2CMsgRecordMongo m1 = buildSourceMsg("msg-1", SOURCE_CHAT_ID, "150", "100", "你好", 1, 1000L);
        ImC2CMsgRecordMongo m2 = buildSourceMsg("msg-2", SOURCE_CHAT_ID, "100", "150", "在的", 1, 2000L);
        when(mongoRepository.findByChatIdAndMsgIdIn(SOURCE_CHAT_ID, Arrays.asList("1", "2")))
                .thenReturn(Arrays.asList(m1, m2));

        // 昵称查询
        ImUserDO u1 = new ImUserDO();
        u1.setUserId("150");
        u1.setUserFullName("李四");
        u1.setUserName("lisi");
        ImUserDO u2 = new ImUserDO();
        u2.setUserId("100");
        u2.setUserFullName("张三");
        u2.setUserName("zhangsan");
        when(imUserMapper.selectList(any())).thenReturn(Arrays.asList(u1, u2));

        when(snowflakeIdService.generateSimpleMessageId()).thenReturn("99999");

        MergeForwardRequest req = new MergeForwardRequest();
        req.setSourceChatId(SOURCE_CHAT_ID);
        req.setTargetChatId(TARGET_CHAT_ID);
        req.setMsgIds(Arrays.asList(1L, 2L));
        req.setUserId(FORWARDER_ID);

        // Act
        String newMsgId = service.mergeForward(req);

        // Assert 1: 返回的是新生成的 msgId
        assertEquals("99999", newMsgId);

        // Assert 2: 走 sendC2CMsgDeal（不是直接 mongoTemplate.insert）
        ArgumentCaptor<C2CSendMsgAO> captor = ArgumentCaptor.forClass(C2CSendMsgAO.class);
        verify(c2CSendMsgHandler, times(1)).sendC2CMsgDeal(captor.capture());
        verifyNoMoreInteractions(c2CSendMsgHandler);

        C2CSendMsgAO sent = captor.getValue();
        assertEquals("99999", sent.getMsgId(), "msgId 必须是新生成的雪花 ID");
        assertEquals(FORWARDER_ID, sent.getFromUserId(), "fromUserId 必须是转发者本人");
        assertEquals("200", sent.getToUserId(), "toUserId 必须是目标会话的另一方");
        assertEquals(TARGET_CHAT_ID, sent.getChatId(), "chatId 必须是目标会话");
        assertEquals(11, sent.getMsgFormat(), "msgFormat 必须是 11（客户端 MessageType.mergeForward）");

        // Assert 3: content 结构对齐客户端契约
        JSONObject content = JSONUtil.parseObj(sent.getMsgContent());
        assertNotNull(content.getStr("title"), "title 必须存在");
        assertEquals(2, content.getInt("msgCount", 0), "msgCount 必须等于消息条数");
        assertNotNull(content.getJSONArray("messages"), "messages 必须存在且是数组");
        assertEquals(2, content.getJSONArray("messages").size());

        // 每条消息必须有 nickname + content（客户端摘要渲染依赖这两个字段）
        JSONObject item0 = content.getJSONArray("messages").getJSONObject(0);
        assertNotNull(item0.getStr("nickname"), "每条消息必须有 nickname");
        assertNotNull(item0.getStr("content"), "每条消息必须有 content");
        assertEquals("李四", item0.getStr("nickname"), "nickname 应取 userFullName 优先");
        assertEquals("你好", item0.getStr("content"));

        // 携带源会话信息（用于将来"查看原会话"等扩展）
        assertEquals(SOURCE_CHAT_ID, content.getStr("sourceChatId"), "必须携带 sourceChatId");
    }

    /** 群聊源 → 单聊目标：必须支持（此前被 validateC2CParticipant(source) 拒绝） */
    @Test
    void mergeForward_groupSourceToC2CTarget_publishesMergeMessage() {
        ImGroupMsgRecordMongo m1 = new ImGroupMsgRecordMongo();
        m1.setMsgId("msg-1");
        m1.setChatId("100-2-g0");
        m1.setFromUserId("150");
        m1.setMsgContent("群消息");
        m1.setMsgFormat(1);
        m1.setMsgCreateTime(1000L);
        when(groupRepository.findByChatIdAndMsgIdIn("100-2-g0", Collections.singletonList("1")))
                .thenReturn(Collections.singletonList(m1));
        when(groupMemberService.selectGroupIdsByUserId(FORWARDER_ID))
                .thenReturn(Collections.singletonList("g0"));
        when(imUserMapper.selectList(any())).thenReturn(Collections.emptyList());
        when(snowflakeIdService.generateSimpleMessageId()).thenReturn("777");

        MergeForwardRequest req = new MergeForwardRequest();
        req.setSourceChatId("100-2-g0");
        req.setTargetChatId(TARGET_CHAT_ID);
        req.setMsgIds(Collections.singletonList(1L));
        req.setUserId(FORWARDER_ID);

        String newMsgId = service.mergeForward(req);

        assertEquals("777", newMsgId);
        ArgumentCaptor<C2CSendMsgAO> captor = ArgumentCaptor.forClass(C2CSendMsgAO.class);
        verify(c2CSendMsgHandler).sendC2CMsgDeal(captor.capture());
        C2CSendMsgAO sent = captor.getValue();
        assertEquals(TARGET_CHAT_ID, sent.getChatId());
        assertEquals(11, sent.getMsgFormat());
        JSONObject content = JSONUtil.parseObj(sent.getMsgContent());
        assertEquals("100-2-g0", content.getStr("sourceChatId"));
        assertEquals("150", content.getJSONArray("messages").getJSONObject(0).getStr("nickname"));
    }

    /**
     * 昵称兜底：用户表查不到时，nickname 退化为 fromUserId（不能为 null，否则客户端摘要渲染为 ": 内容"）
     */
    @Test
    void mergeForward_userNotFound_nicknameFallsBackToUserId() {
        ImC2CMsgRecordMongo m1 = buildSourceMsg("msg-1", SOURCE_CHAT_ID, "150", "100", "你好", 1, 1000L);
        when(mongoRepository.findByChatIdAndMsgIdIn(anyString(), anyList()))
                .thenReturn(Collections.singletonList(m1));
        when(imUserMapper.selectList(any())).thenReturn(Collections.emptyList());
        when(snowflakeIdService.generateSimpleMessageId()).thenReturn("88888");

        MergeForwardRequest req = new MergeForwardRequest();
        req.setSourceChatId(SOURCE_CHAT_ID);
        req.setTargetChatId(TARGET_CHAT_ID);
        req.setMsgIds(Collections.singletonList(1L));
        req.setUserId(FORWARDER_ID);

        service.mergeForward(req);

        ArgumentCaptor<C2CSendMsgAO> captor = ArgumentCaptor.forClass(C2CSendMsgAO.class);
        verify(c2CSendMsgHandler).sendC2CMsgDeal(captor.capture());
        JSONObject content = JSONUtil.parseObj(captor.getValue().getMsgContent());
        // 查不到昵称 → 兜底用 fromUserId（待 TODO：接入更完善的用户信息源时改为真实昵称）
        assertEquals("150", content.getJSONArray("messages").getJSONObject(0).getStr("nickname"));
    }

    /**
     * CH7W-050：content 里的 avatarUrl 必须是网关白名单短码的完整 URL——
     * 此前下发裸相对路径，客户端直拼文件接口被网关鉴权拦截（HTTP 200 + JSON code=-13
     * 假成功），转发预览页头像必挂。服务端职责：统一转 fileBaseUrl + "s/&lt;base64&gt;"。
     */
    @Test
    void mergeForward_avatarUrlIsGatewayShortCodeFullLink() {
        ImC2CMsgRecordMongo m1 = buildSourceMsg("msg-1", SOURCE_CHAT_ID, "150", "100", "你好", 1, 1000L);
        when(mongoRepository.findByChatIdAndMsgIdIn(anyString(), anyList()))
                .thenReturn(Collections.singletonList(m1));
        ImUserDO u1 = new ImUserDO();
        u1.setUserId("150");
        u1.setUserFullName("李四");
        u1.setUserName("lisi");
        u1.setHeadImage("148047210496/avatar/a0daf6ac-a7e8-4027-a42f-90da617db491.jpg");
        when(imUserMapper.selectList(any())).thenReturn(Collections.singletonList(u1));
        when(userProfileService.buildAvatarAccessUrl(u1.getHeadImage()))
                .thenReturn("http://47.93.209.60:8090/im-business/api/file/s/MTQ4MDQ3MjEwNDk2");
        when(snowflakeIdService.generateSimpleMessageId()).thenReturn("5555");

        MergeForwardRequest req = new MergeForwardRequest();
        req.setSourceChatId(SOURCE_CHAT_ID);
        req.setTargetChatId(TARGET_CHAT_ID);
        req.setMsgIds(Collections.singletonList(1L));
        req.setUserId(FORWARDER_ID);

        service.mergeForward(req);

        ArgumentCaptor<C2CSendMsgAO> captor = ArgumentCaptor.forClass(C2CSendMsgAO.class);
        verify(c2CSendMsgHandler).sendC2CMsgDeal(captor.capture());
        JSONObject item0 = JSONUtil.parseObj(captor.getValue().getMsgContent())
                .getJSONArray("messages").getJSONObject(0);
        String avatarUrl = item0.getStr("avatarUrl");
        assertNotNull(avatarUrl, "avatarUrl 必须存在（走查8轮带回头像）");
        assertTrue(avatarUrl.startsWith("http"), "avatarUrl 必须是完整 URL：" + avatarUrl);
        assertTrue(avatarUrl.contains("/api/file/s/"),
                "avatarUrl 必须是网关白名单 s/<base64> 短码格式（裸相对路径=200+JSON 假成功）：" + avatarUrl);
    }

    /** 越权：转发者不在源会话 → IllegalArgumentException + 不调 sendC2CMsgDeal */
    @Test
    void mergeForward_forwarderNotInSource_throws() {
        MergeForwardRequest req = new MergeForwardRequest();
        req.setSourceChatId(SOURCE_CHAT_ID); // 参与者 100, 150
        req.setTargetChatId(TARGET_CHAT_ID); // 参与者 100, 200
        req.setMsgIds(Collections.singletonList(1L));
        req.setUserId("999");                // 既不在 source 也不在 target

        IllegalArgumentException ex = assertThrows(IllegalArgumentException.class,
                () -> service.mergeForward(req));
        assertTrue(ex.getMessage().contains("源会话"), "异常信息应点明越权场景");

        verify(mongoRepository, never()).findByChatIdAndMsgIdIn(anyString(), anyList());
        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    /** 越权：转发者在源会话但不在目标会话 → IllegalArgumentException + 不调 sendC2CMsgDeal */
    @Test
    void mergeForward_forwarderNotInTarget_throws() {
        MergeForwardRequest req = new MergeForwardRequest();
        req.setSourceChatId(SOURCE_CHAT_ID); // 参与者 100, 150
        req.setTargetChatId(TARGET_CHAT_ID); // 参与者 100, 200
        req.setMsgIds(Collections.singletonList(1L));
        req.setUserId("150");                // 在 source 但不在 target

        IllegalArgumentException ex = assertThrows(IllegalArgumentException.class,
                () -> service.mergeForward(req));
        assertTrue(ex.getMessage().contains("目标会话"), "异常信息应点明越权场景");

        // 源会话校验先过、目标会话校验失败，所以源消息查询不应该被触发（也不应该推送）
        verify(mongoRepository, never()).findByChatIdAndMsgIdIn(anyString(), anyList());
        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    /** 源消息一条都没找到 → IllegalArgumentException + 不调 sendC2CMsgDeal */
    @Test
    void mergeForward_sourceMessagesNotFound_throws() {
        when(mongoRepository.findByChatIdAndMsgIdIn(anyString(), anyList()))
                .thenReturn(Collections.emptyList());

        MergeForwardRequest req = new MergeForwardRequest();
        req.setSourceChatId(SOURCE_CHAT_ID);
        req.setTargetChatId(TARGET_CHAT_ID);
        req.setMsgIds(Collections.singletonList(999L));
        req.setUserId(FORWARDER_ID);

        assertThrows(IllegalArgumentException.class, () -> service.mergeForward(req));

        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    /** 参数校验：sourceChatId 为空 → IllegalArgumentException */
    @Test
    void mergeForward_blankSourceChatId_throws() {
        MergeForwardRequest req = new MergeForwardRequest();
        req.setSourceChatId("");
        req.setTargetChatId(TARGET_CHAT_ID);
        req.setMsgIds(Collections.singletonList(1L));
        req.setUserId(FORWARDER_ID);

        assertThrows(IllegalArgumentException.class, () -> service.mergeForward(req));
        verify(c2CSendMsgHandler, never()).sendC2CMsgDeal(any());
    }

    private static ImC2CMsgRecordMongo buildSourceMsg(String msgId, String chatId,
                                                     String fromUserId, String toUserId,
                                                     String content, int msgFormat, Long createTime) {
        ImC2CMsgRecordMongo m = new ImC2CMsgRecordMongo();
        m.setMsgId(msgId);
        m.setChatId(chatId);
        m.setFromUserId(fromUserId);
        m.setToUserId(toUserId);
        m.setMsgContent(content);
        m.setMsgFormat(msgFormat);
        m.setMsgCreateTime(createTime);
        return m;
    }

    // 保留 List import 以兼容 future 扩展（如批量断言 messages 数组顺序）
    @SuppressWarnings("unused")
    private static List<Object> unused() {
        return Collections.emptyList();
    }
}
