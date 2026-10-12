package com.xzll.business.service.impl;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.xzll.business.config.nacos.AssistantAiConfig;
import com.xzll.business.entity.mysql.AssistantGroupConfig;
import com.xzll.business.entity.mysql.AssistantIndexGrant;
import com.xzll.business.entity.mysql.AssistantTask;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.AssistantGroupConfigMapper;
import com.xzll.business.mapper.AssistantIndexGrantMapper;
import com.xzll.business.mapper.AssistantTaskMapper;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.service.AssistantIndexService;
import com.xzll.business.service.AssistantTaskService;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.util.msgId.SnowflakeIdService;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.contains;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 群助手服务单元测试（CH12-D）。
 *
 * 覆盖：非管理员启用被拒、启用建配置/机器人入群/群公开授权、
 * 结构化提及触发边界（非机器人ID/机器人自身/未启用/命中触发）。
 */
class AssistantGroupServiceImplTest {

    private AssistantGroupServiceImpl service;
    private AssistantGroupConfigMapper configMapper;
    private AssistantIndexGrantMapper grantMapper;
    private AssistantIndexService indexService;
    private AssistantTaskService assistantTaskService;
    private ImGroupMemberMapper groupMemberMapper;
    private SnowflakeIdService snowflakeIdService;
    private AssistantAiConfig aiConfig;

    private static final String BOT = "888";
    private static final String GROUP = "9";

    @BeforeAll
    static void initTableInfo() {
        com.baomidou.mybatisplus.core.metadata.TableInfoHelper.initTableInfo(
                new org.apache.ibatis.builder.MapperBuilderAssistant(
                        new com.baomidou.mybatisplus.core.MybatisConfiguration(), ""),
                AssistantGroupConfig.class);
        com.baomidou.mybatisplus.core.metadata.TableInfoHelper.initTableInfo(
                new org.apache.ibatis.builder.MapperBuilderAssistant(
                        new com.baomidou.mybatisplus.core.MybatisConfiguration(), ""),
                AssistantIndexGrant.class);
        com.baomidou.mybatisplus.core.metadata.TableInfoHelper.initTableInfo(
                new org.apache.ibatis.builder.MapperBuilderAssistant(
                        new com.baomidou.mybatisplus.core.MybatisConfiguration(), ""),
                ImGroupMember.class);
        com.baomidou.mybatisplus.core.metadata.TableInfoHelper.initTableInfo(
                new org.apache.ibatis.builder.MapperBuilderAssistant(
                        new com.baomidou.mybatisplus.core.MybatisConfiguration(), ""),
                AssistantTask.class);
    }

    @BeforeEach
    void setUp() {
        service = new AssistantGroupServiceImpl();
        configMapper = mock(AssistantGroupConfigMapper.class);
        grantMapper = mock(AssistantIndexGrantMapper.class);
        indexService = mock(AssistantIndexService.class);
        assistantTaskService = mock(AssistantTaskService.class);
        groupMemberMapper = mock(ImGroupMemberMapper.class);
        snowflakeIdService = mock(SnowflakeIdService.class);
        aiConfig = new AssistantAiConfig();
        aiConfig.setBotUserId(BOT);

        ReflectionTestUtils.setField(service, "configMapper", configMapper);
        ReflectionTestUtils.setField(service, "grantMapper", grantMapper);
        ReflectionTestUtils.setField(service, "indexService", indexService);
        ReflectionTestUtils.setField(service, "assistantTaskService", assistantTaskService);
        ReflectionTestUtils.setField(service, "groupMemberMapper", groupMemberMapper);
        ReflectionTestUtils.setField(service, "aiConfig", aiConfig);
        ReflectionTestUtils.setField(service, "snowflakeIdService", snowflakeIdService);
        when(snowflakeIdService.generateSimpleMessageId()).thenReturn("123");
    }

    private ImGroupMember member(int role) {
        ImGroupMember m = new ImGroupMember();
        m.setGroupId(GROUP);
        m.setUserId("100");
        m.setMemberRole(role);
        return m;
    }

    // ------------------------------------------------------------ 启用

    @Test
    void enable_rejectsNormalMember() {
        when(groupMemberMapper.selectList(any())).thenReturn(List.of(member(3)));
        assertTrue(service.enable("100", GROUP).getCode() != 1,
                "普通成员启用必须被拒（方案 §2）");
        verify(configMapper, never()).insert(any(AssistantGroupConfig.class));
    }

    @Test
    void enable_rejectsWhenBotNotConfigured() {
        when(groupMemberMapper.selectList(any())).thenReturn(List.of(member(1)));
        aiConfig.setBotUserId(null);
        assertTrue(service.enable("100", GROUP).getCode() != 1);
    }

    @Test
    void enable_byOwnerCreatesConfigGrantAndBotMembership() {
        when(groupMemberMapper.selectList(any())).thenReturn(List.of(member(1)));
        when(configMapper.selectOne(any())).thenReturn(null);
        when(groupMemberMapper.selectCount(any())).thenReturn(0L);
        when(grantMapper.selectOne(any())).thenReturn(null);
        when(configMapper.insert(any(AssistantGroupConfig.class))).thenReturn(1);
        when(grantMapper.insert(any(AssistantIndexGrant.class))).thenReturn(1);
        when(groupMemberMapper.insert(any(ImGroupMember.class))).thenReturn(1);

        WebBaseResponse<Object> resp = service.enable("100", GROUP);

        assertEquals(1, resp.getCode());
        ArgumentCaptor<AssistantGroupConfig> configCaptor =
                ArgumentCaptor.forClass(AssistantGroupConfig.class);
        verify(configMapper).insert(configCaptor.capture());
        assertEquals(BOT, configCaptor.getValue().getBotUserId());
        // 机器人以普通成员入群
        verify(groupMemberMapper).insert(any(ImGroupMember.class));
        // 群公开授权：可见下界=启用时间，类型 GROUP_PUBLIC
        ArgumentCaptor<AssistantIndexGrant> grantCaptor =
                ArgumentCaptor.forClass(AssistantIndexGrant.class);
        verify(grantMapper).insert(grantCaptor.capture());
        assertEquals(AssistantIndexGrant.TYPE_GROUP_PUBLIC, grantCaptor.getValue().getGrantType());
        assertTrue(grantCaptor.getValue().getVisibleFromMs() > 0);
    }

    @Test
    void disable_revokesGroupGrant() {
        when(groupMemberMapper.selectList(any())).thenReturn(List.of(member(1)));
        AssistantIndexGrant grant = new AssistantIndexGrant();
        grant.setId(555L);
        grant.setGrantType(AssistantIndexGrant.TYPE_GROUP_PUBLIC);
        when(grantMapper.selectOne(any())).thenReturn(grant);

        assertEquals(1, service.disable("100", GROUP).getCode());
        verify(indexService).revokeGrant(555L, "群助手停用");
        // 走查12项#9：停用必须解除机器人成员关系（否则成员列表/@候选仍见 AI 助手）
        verify(groupMemberMapper).delete(any());
    }

    // ------------------------------------------------------------ 提及触发

    @Test
    void mention_ignoresNonBotMention() {
        service.handleGroupMention("100-2-9", GROUP, "100", "@AI 帮我总结", "m1",
                List.of("777")); // 结构化提及命中的是别人，不是机器人
        verify(assistantTaskService, never()).createGroupMentionTask(
                anyString(), anyString(), anyString(), anyString(), anyString(), anyString(), eq(0L));
    }

    @Test
    void mention_ignoresBotOwnMessage() {
        service.handleGroupMention("100-2-9", GROUP, BOT, "机器人回复", "m1", List.of(BOT));
        verify(assistantTaskService, never()).createGroupMentionTask(
                anyString(), anyString(), anyString(), anyString(), anyString(), anyString(), eq(0L));
    }

    @Test
    void mention_ignoresWhenDisabled() {
        AssistantGroupConfig config = new AssistantGroupConfig();
        config.setGroupId(GROUP);
        config.setEnabled(0);
        config.setBotUserId(BOT);
        when(configMapper.selectOne(any())).thenReturn(config);
        service.handleGroupMention("100-2-9", GROUP, "100", "内容", "m1", List.of(BOT));
        verify(assistantTaskService, never()).createGroupMentionTask(
                anyString(), anyString(), anyString(), anyString(), anyString(), anyString(), eq(0L));
    }

    @Test
    void mention_triggersTaskOnBotMention() {
        AssistantGroupConfig config = new AssistantGroupConfig();
        config.setGroupId(GROUP);
        config.setEnabled(1);
        config.setBotUserId(BOT);
        config.setEnabledAtMs(1000L);
        when(configMapper.selectOne(any())).thenReturn(config);

        service.handleGroupMention("100-2-9", GROUP, "100", "@消息助手 帮我总结", "m1",
                List.of(BOT));

        verify(assistantTaskService).createGroupMentionTask(
                eq(GROUP), eq("100-2-9"), eq(BOT), eq("100"),
                eq("@消息助手 帮我总结"), eq("m1"), eq(1000L));
    }
}
