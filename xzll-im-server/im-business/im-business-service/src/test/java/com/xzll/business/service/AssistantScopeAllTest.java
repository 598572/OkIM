package com.xzll.business.service;

import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.entity.mysql.AssistantIndexGrant;
import com.xzll.business.service.AssistantIndexService;
import com.xzll.business.entity.mysql.AssistantTask;
import com.xzll.business.mapper.AssistantIndexGrantMapper;
import com.xzll.business.service.impl.AssistantScopeService;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.List;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

/**
 * M3 跨会话（scope=ALL）：授权聚合现算 + 回源集合过滤 + 内存复核 + chatId 透出。
 */
class AssistantScopeAllTest {

    private static final long T1 = 1_700_000_000_000L;
    private static final long T2 = 1_700_000_864_000L;
    private static final String C2C_CHAT = "100-1-100-200";
    private static final String GROUP_CHAT = "100-2-9527";

    @BeforeAll
    static void initTableInfo() {
        com.baomidou.mybatisplus.core.metadata.TableInfoHelper.initTableInfo(
                new org.apache.ibatis.builder.MapperBuilderAssistant(
                        new com.baomidou.mybatisplus.core.MybatisConfiguration(), ""),
                AssistantIndexGrant.class);
    }

    private AssistantScopeService scopeService;
    private GroupMemberService groupMemberService;
    private AssistantMessageReader reader;
    private MongoTemplate mongoTemplate;
    private AssistantIndexGrantMapper grantMapper;

    @BeforeEach
    void setUp() {
        grantMapper = mock(AssistantIndexGrantMapper.class);
        groupMemberService = mock(GroupMemberService.class);
        when(groupMemberService.selectGroupIdsByUserId("100")).thenReturn(List.of("9527"));
        scopeService = new AssistantScopeService();
        ReflectionTestUtils.setField(scopeService, "grantMapper", grantMapper);
        ReflectionTestUtils.setField(scopeService, "groupMemberService", groupMemberService);

        mongoTemplate = mock(MongoTemplate.class);
        var conversationSettingsService = mock(ConversationSettingsService.class);
        when(conversationSettingsService.getClearTime(any(), any())).thenReturn(null);
        reader = new AssistantMessageReader();
        ReflectionTestUtils.setField(reader, "mongoTemplate", mongoTemplate);
        ReflectionTestUtils.setField(reader, "conversationSettingsService", conversationSettingsService);
        ReflectionTestUtils.setField(reader, "groupMemberService", groupMemberService);
        ReflectionTestUtils.setField(reader, "scopeService", scopeService);
        var imUserMapper = mock(com.xzll.business.mapper.ImUserMapper.class);
        when(imUserMapper.selectList(any())).thenReturn(java.util.List.of());
        ReflectionTestUtils.setField(reader, "imUserMapper", imUserMapper);
    }

    private AssistantTask scopeAllTask() {
        AssistantTask task = new AssistantTask();
        task.setId(1L);
        task.setUserId("100");
        task.setChatId(""); // scope=ALL 编码
        task.setTaskType("QUESTION");
        task.setRangeStartMs(T1);
        task.setRangeEndMs(T2);
        return task;
    }

    private void grants(AssistantIndexGrant... list) {
        when(grantMapper.selectList(any())).thenReturn(List.of(list));
    }

    private AssistantIndexGrant grant(String type, String userId, String chatId,
                                      String status, Long visibleFromMs) {
        AssistantIndexGrant g = new AssistantIndexGrant();
        g.setId(1L);
        g.setGrantType(type);
        g.setUserId(userId);
        g.setChatId(chatId);
        g.setStatus(status);
        g.setVisibleFromMs(visibleFromMs);
        return g;
    }

    // ---------------------------------------------------------- 授权聚合

    @Test
    void authorizedChats_unionPersonalAndMemberGroups_excludesRevokedAndNonMember() {
        grants(grant(AssistantIndexGrant.TYPE_PERSONAL, "100", C2C_CHAT,
                        AssistantIndexGrant.STATUS_ACTIVE, 0L),
                grant(AssistantIndexGrant.TYPE_GROUP_PUBLIC, null, GROUP_CHAT,
                        AssistantIndexGrant.STATUS_ACTIVE, 0L),
                // 非成员群公开授权：即便 ACTIVE 也不进集合
                grant(AssistantIndexGrant.TYPE_GROUP_PUBLIC, null, "100-2-9999",
                        AssistantIndexGrant.STATUS_ACTIVE, 0L),
                // 已撤销个人授权：不进集合
                grant(AssistantIndexGrant.TYPE_PERSONAL, "100", "100-1-100-300",
                        AssistantIndexGrant.STATUS_REVOKED, 0L));

        var chats = scopeService.authorizedChats("100");
        assertEquals(2, chats.size(), "个人授权 + 我所在群的公开授权");
        assertTrue(chats.stream().anyMatch(c -> C2C_CHAT.equals(c.chatId())));
        assertTrue(chats.stream().anyMatch(c -> GROUP_CHAT.equals(c.chatId())));
        assertEquals(2, scopeService.authorizedGrantIds("100").size());
    }

    @Test
    void currentAuthorizedChats_backfillsGrantsForAllCurrentChats() {
        // M3 契约收口：scope=ALL 授权集合=本人当前全部可见会话（未用过助手的
        // 会话自动 ensurePersonalGrant + 异步回填），与「全部会话」文案一致。
        // 单聊枚举覆写为固定值（Mongo distinct 链路在集成层验证，本用例聚焦聚合契约）。
        scopeService = new AssistantScopeService() {
            @Override
            protected java.util.List<String> fetchC2CChatIds(String uid) {
                // 模拟正常枚举结果（脏 chatId 由 fetchC2CChatIds 内部过滤，
                // 覆写模拟的是其输出）
                return java.util.List.of("100-1-100-300");
            }
        };
        ReflectionTestUtils.setField(scopeService, "grantMapper", grantMapper);
        ReflectionTestUtils.setField(scopeService, "groupMemberService", groupMemberService);
        var indexService = mock(AssistantIndexService.class);
        ReflectionTestUtils.setField(scopeService, "indexService", indexService);
        when(groupMemberService.selectGroupIdsByUserId("100")).thenReturn(List.of("9527", "9999"));
        grants(); // 起始无任何授权
        var g1 = grant(AssistantIndexGrant.TYPE_PERSONAL, "100", "100-2-9527",
                AssistantIndexGrant.STATUS_ACTIVE, 0L);
        g1.setId(1L);
        var g2 = grant(AssistantIndexGrant.TYPE_PERSONAL, "100", "100-1-100-300",
                AssistantIndexGrant.STATUS_ACTIVE, 0L);
        g2.setId(2L);
        var g3 = grant(AssistantIndexGrant.TYPE_PERSONAL, "100", "100-2-9999",
                AssistantIndexGrant.STATUS_ACTIVE, 0L);
        g3.setId(3L);
        when(indexService.ensurePersonalGrant(any(), any(), any()))
                .thenAnswer(inv -> {
                    System.out.println("[DEBUG] ensure args=" + inv.getArgument(0)
                            + "," + inv.getArgument(1) + "," + inv.getArgument(2));
                    String cid = inv.getArgument(1);
                    System.out.println("[DEBUG] ensure uid=" + inv.getArgument(0)
                            + " chatId=" + cid + " type=" + inv.getArgument(2));
                    if ("100-2-9527".equals(cid)) return g1;
                    if ("100-1-100-300".equals(cid)) return g2;
                    if ("100-2-9999".equals(cid)) return g3;
                    return null;
                });
        when(grantMapper.insert(any(AssistantIndexGrant.class))).thenReturn(1);

        assertSame(indexService,
                ReflectionTestUtils.getField(scopeService, "indexService"),
                "注入的 indexService 必须是当前 scopeService 持有的实例");

        var chats = scopeService.currentAuthorizedChats("100");

        var ids = chats.stream().map(AssistantScopeService.AuthorizedChat::chatId).toList();
        assertTrue(ids.contains("100-2-9527"), "群成员会话在集合");
        assertTrue(ids.contains("100-1-100-300"), "单聊自动补授权");
        assertTrue(ids.contains("100-2-9999"), "群成员会话自动补授权");
        org.mockito.Mockito.verify(indexService).ensurePersonalGrant(
                eq("100"), eq("100-1-100-300"), eq("C2C"));
    }

    @Test
    void authorizedChats_excludesPersonalGroupGrantAfterLeavingGroup() {
        // P1（独立复核 2026-10-07 反例）：用户在群内用过个人助手产生 PERSONAL
        // ACTIVE 群授权，退群/被移出后成员资格消失——授权必须即刻失效，
        // 否则 scope=ALL 会继续取回退群前的群原文（fail-closed）。
        when(groupMemberService.selectGroupIdsByUserId("100")).thenReturn(List.of()); // 已不在任何群
        grants(grant(AssistantIndexGrant.TYPE_PERSONAL, "100", "100-2-9527",
                AssistantIndexGrant.STATUS_ACTIVE, 0L));

        var chats = scopeService.authorizedChats("100");

        assertTrue(chats.isEmpty(), "退群后的 PERSONAL 群授权必须被成员资格校验排除");
    }

    @Test
    void authorizedChats_excludesPersonalGrantBelongingToAnotherUser() {
        // 纵深：PERSONAL 授权行 userId 与请求者不一致（串号/伪造）一律排除
        grants(grant(AssistantIndexGrant.TYPE_PERSONAL, "999", C2C_CHAT,
                AssistantIndexGrant.STATUS_ACTIVE, 0L));
        when(groupMemberService.selectGroupIdsByUserId("100")).thenReturn(List.of("9527"));

        assertTrue(scopeService.authorizedChats("100").isEmpty(),
                "他人 PERSONAL 授权不得进入本人授权集合");
    }

    @Test
    void authorizedChats_emptyWhenNoGrants() {
        grants();
        assertTrue(scopeService.authorizedChats("100").isEmpty());
    }

    // ---------------------------------------------------------- 回源集合化

    @Test
    void readByMsgIds_scopeAll_queriesBothCollectionsAndCarriesChatId() {
        grants(grant(AssistantIndexGrant.TYPE_PERSONAL, "100", C2C_CHAT,
                        AssistantIndexGrant.STATUS_ACTIVE, 0L),
                grant(AssistantIndexGrant.TYPE_GROUP_PUBLIC, null, GROUP_CHAT,
                        AssistantIndexGrant.STATUS_ACTIVE, 0L));

        ImC2CMsgRecordMongo c2c = new ImC2CMsgRecordMongo();
        c2c.setChatId(C2C_CHAT);
        c2c.setMsgId("7001");
        c2c.setMsgContent("单聊里的安排");
        c2c.setMsgCreateTime(T1 + 10);
        c2c.setMsgFormat(1);
        ImGroupMsgRecordMongo group = new ImGroupMsgRecordMongo();
        group.setChatId(GROUP_CHAT);
        group.setMsgId("7002");
        group.setFromNickname("小周");
        group.setMsgContent("群里的预算");
        group.setMsgCreateTime(T1 + 20);
        group.setMsgFormat(1);
        when(mongoTemplate.find(any(), eq(ImC2CMsgRecordMongo.class))).thenReturn(List.of(c2c));
        when(mongoTemplate.find(any(), eq(ImGroupMsgRecordMongo.class))).thenReturn(List.of(group));

        var out = reader.readByMsgIds(scopeAllTask(), List.of("7001", "7002"));

        assertEquals(2, out.size(), "跨单聊/群聊两集合合并取回");
        assertTrue(out.stream().anyMatch(m -> C2C_CHAT.equals(m.get("chatId"))
                && "7001".equals(m.get("msgId"))), "slim map 必须携带 chatId（跨会话引用回跳用）");
        assertTrue(out.stream().anyMatch(m -> GROUP_CHAT.equals(m.get("chatId"))
                && "7002".equals(m.get("msgId"))));
    }

    @Test
    void readByMsgIds_scopeAll_dropsMessageOutsideAuthorizedChatOrBelowGrantFloor() {
        grants(grant(AssistantIndexGrant.TYPE_GROUP_PUBLIC, null, GROUP_CHAT,
                AssistantIndexGrant.STATUS_ACTIVE, T1 + 1000L)); // 授权下界在 T1+1000

        // 非授权会话的消息 + 授权会话但早于授权下界的消息：内存复核都必须剔除
        ImGroupMsgRecordMongo foreign = new ImGroupMsgRecordMongo();
        foreign.setChatId("100-2-9999");
        foreign.setMsgId("8001");
        foreign.setMsgCreateTime(T1 + 10);
        ImGroupMsgRecordMongo belowFloor = new ImGroupMsgRecordMongo();
        belowFloor.setChatId(GROUP_CHAT);
        belowFloor.setMsgId("8002");
        belowFloor.setMsgCreateTime(T1 + 10); // < 授权下界
        when(mongoTemplate.find(any(), eq(ImC2CMsgRecordMongo.class))).thenReturn(List.of());
        when(mongoTemplate.find(any(), eq(ImGroupMsgRecordMongo.class)))
                .thenReturn(List.of(foreign, belowFloor));

        var out = reader.readByMsgIds(scopeAllTask(), List.of("8001", "8002"));

        assertTrue(out.isEmpty(), "授权集合外的消息与授权下界前的消息都不得回源给模型");
    }

    @Test
    void readByMsgIds_scopeAll_noGrantsFailsClosed() {
        grants();
        assertThrows(IllegalStateException.class,
                () -> reader.readByMsgIds(scopeAllTask(), List.of("7001")),
                "授权集合为空必须拒绝（fail-closed）");
    }

    @org.junit.jupiter.api.Test
    void readByMsgIds_scopeAll_fillsMissingNicknameFromUserTable() {
        // C2C 消息 Mongo 不存昵称：slim map 的 fromNickname 必须由 im_user 批量回源补齐
        var imUserMapper = mock(com.xzll.business.mapper.ImUserMapper.class);
        com.xzll.common.pojo.entity.ImUserDO u = new com.xzll.common.pojo.entity.ImUserDO();
        u.setUserId("146537663488");
        u.setUserFullName("群主小张");
        org.mockito.Mockito.when(imUserMapper.selectList(org.mockito.ArgumentMatchers.any()))
                .thenReturn(java.util.List.of(u));
        ReflectionTestUtils.setField(reader, "imUserMapper", imUserMapper);

        grants(grant(AssistantIndexGrant.TYPE_GROUP_PUBLIC, null, GROUP_CHAT,
                AssistantIndexGrant.STATUS_ACTIVE, 0L));
        ImGroupMsgRecordMongo group = new ImGroupMsgRecordMongo();
        group.setChatId(GROUP_CHAT);
        group.setMsgId("7002");
        group.setFromUserId("146537663488");
        group.setFromNickname(null); // 群消息存量也可能缺昵称
        group.setMsgContent("原文");
        group.setMsgCreateTime(T1 + 20);
        group.setMsgFormat(1);
        when(mongoTemplate.find(any(), eq(ImC2CMsgRecordMongo.class))).thenReturn(java.util.List.of());
        when(mongoTemplate.find(any(), eq(ImGroupMsgRecordMongo.class))).thenReturn(java.util.List.of(group));

        var out = reader.readByMsgIds(scopeAllTask(), java.util.List.of("7002"));

        assertEquals(1, out.size());
        assertEquals("群主小张", out.get(0).get("fromNickname"),
                "昵称为空时必须回源 im_user 补齐（跨会话 pill 不向用户展示裸 userId）");
    }
}
