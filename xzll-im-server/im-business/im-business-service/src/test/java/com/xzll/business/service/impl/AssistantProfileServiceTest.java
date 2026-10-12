package com.xzll.business.service.impl;

import com.baomidou.mybatisplus.core.conditions.Wrapper;
import com.xzll.business.entity.mysql.ImFriendRelation;
import com.xzll.business.entity.mysql.ImGroup;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImFriendRelationMapper;
import com.xzll.business.mapper.ImGroupMapper;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.service.GroupMemberService;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

/**
 * M3+ 能力扩展：助手个人数据只读查询（get_my_stats 工具后端）。
 * 仅本人数据：好友数按双向关系统计、群列表按成员资格现查。
 */
class AssistantProfileServiceTest {

    /** 无 Spring 容器的单测需要手动注册表信息，否则 LambdaWrapper 抛 can not find lambda cache */
    @org.junit.jupiter.api.BeforeAll
    static void initTableInfo() {
        for (Class<?> entity : List.of(ImFriendRelation.class, ImGroup.class, ImGroupMember.class,
                            com.xzll.common.pojo.entity.ImUserDO.class)) {
            com.baomidou.mybatisplus.core.metadata.TableInfoHelper.initTableInfo(
                    new org.apache.ibatis.builder.MapperBuilderAssistant(
                            new com.baomidou.mybatisplus.core.MybatisConfiguration(), ""),
                    entity);
        }
    }

    private AssistantProfileService service;
    private ImFriendRelationMapper friendMapper;
    private ImGroupMapper groupMapper;
    private ImGroupMemberMapper groupMemberMapper;
    private GroupMemberService groupMemberService;
    private org.springframework.data.mongodb.core.MongoTemplate mongoTemplate;
    private com.xzll.business.mapper.ImUserMapper imUserMapper;

    @BeforeEach
    void setUp() {
        service = new AssistantProfileService();
        friendMapper = mock(ImFriendRelationMapper.class);
        groupMapper = mock(ImGroupMapper.class);
        groupMemberMapper = mock(ImGroupMemberMapper.class);
        groupMemberService = mock(GroupMemberService.class);
        ReflectionTestUtils.setField(service, "friendRelationMapper", friendMapper);
        ReflectionTestUtils.setField(service, "groupMapper", groupMapper);
        ReflectionTestUtils.setField(service, "groupMemberMapper", groupMemberMapper);
        ReflectionTestUtils.setField(service, "groupMemberService", groupMemberService);
        mongoTemplate = mock(org.springframework.data.mongodb.core.MongoTemplate.class);
        imUserMapper = mock(com.xzll.business.mapper.ImUserMapper.class);
        ReflectionTestUtils.setField(service, "mongoTemplate", mongoTemplate);
        ReflectionTestUtils.setField(service, "imUserMapper", imUserMapper);
    }

    @Test
    void myStats_countsFriendsAndGroupsWithMemberCounts() {
        when(friendMapper.selectCount(any(Wrapper.class))).thenReturn(7L);
        when(groupMemberService.selectGroupIdsByUserId("100")).thenReturn(List.of("9527", "9999"));
        ImGroup g1 = new ImGroup();
        g1.setGroupId("9527");
        g1.setGroupName("测试群聊001");
        g1.setStatus(1);
        when(groupMapper.selectOne(any(Wrapper.class))).thenReturn(g1, (ImGroup) null); // 9999 已解散
        when(groupMemberMapper.selectCount(any(Wrapper.class))).thenReturn(10L);

        Map<String, Object> stats = service.myStats("100");

        assertEquals(7L, stats.get("friendCount"));
        assertEquals(1, stats.get("groupCount"), "已解散群不计入");
        @SuppressWarnings("unchecked")
        List<Map<String, Object>> groups = (List<Map<String, Object>>) stats.get("groups");
        assertEquals("9527", groups.get(0).get("groupId"));
        assertEquals("测试群聊001", groups.get(0).get("groupName"));
        assertEquals(10L, groups.get(0).get("memberCount"));
    }

    @Test
    void myStats_friendQueryIsBidirectionalAndExcludesDeleted() {
        when(friendMapper.selectCount(any(Wrapper.class))).thenReturn(3L);
        when(groupMemberService.selectGroupIdsByUserId("100")).thenReturn(List.of());

        service.myStats("100");

        // 捕获好友查询条件：user_id=me OR friend_id=me 且 delFlag=false
        ArgumentCaptor<Wrapper<ImFriendRelation>> captor =
                ArgumentCaptor.forClass(Wrapper.class);
        org.mockito.Mockito.verify(friendMapper).selectCount(captor.capture());
        String sql = captor.getValue().getSqlSegment();
        assertTrue(sql.contains("OR"), "好友数必须双向统计(user_id 或 friend_id): " + sql);
        assertTrue(sql.contains("del_flag"), "已删除关系不计入: " + sql);
    }

    @Test
    void recentContacts_deduplicatesPeersAndResolvesNames() {
        // 最近 3 条消息：002(我发)、002(我收)、003(我发)——对端去重后 002、003
        org.bson.Document d1 = new org.bson.Document("fromUserId", "100")
                .append("toUserId", "200").append("msgCreateTime", 1791320000001L);
        org.bson.Document d2 = new org.bson.Document("fromUserId", "200")
                .append("toUserId", "100").append("msgCreateTime", 1791320000000L);
        org.bson.Document d3 = new org.bson.Document("fromUserId", "100")
                .append("toUserId", "300").append("msgCreateTime", 1791319000000L);
        var aggResults = new org.springframework.data.mongodb.core.aggregation.AggregationResults<>(
                List.of(d1, d2, d3), new org.bson.Document());
        org.mockito.Mockito.when(mongoTemplate.aggregate(
                org.mockito.ArgumentMatchers.any(org.springframework.data.mongodb.core.aggregation.Aggregation.class),
                org.mockito.ArgumentMatchers.eq("im_c2c_msg_record"),
                org.mockito.ArgumentMatchers.eq(org.bson.Document.class)))
                .thenReturn(aggResults);
        com.xzll.common.pojo.entity.ImUserDO u = new com.xzll.common.pojo.entity.ImUserDO();
        u.setUserId("200");
        u.setUserFullName("小王");
        org.mockito.Mockito.when(imUserMapper.selectList(org.mockito.ArgumentMatchers.any()))
                .thenReturn(List.of(u));

        List<Map<String, Object>> out = service.recentContacts("100");

        assertEquals(2, out.size(), "对端去重：002 出现两次只算一个");
        assertEquals("200", out.get(0).get("userId"));
        assertEquals("小王", out.get(0).get("name"), "昵称解析 userFullName 优先");
        assertEquals("300", out.get(1).get("userId"));
        assertEquals("300", out.get(1).get("name"), "查无用户回退裸 userId");
        // 自己不得出现在最近联系人里
        assertTrue(out.stream().noneMatch(c -> "100".equals(c.get("userId"))));
    }

    @Test
    void myStats_emptyWhenNoGroupsAndNoFriends() {
        when(friendMapper.selectCount(any(Wrapper.class))).thenReturn(0L);
        when(groupMemberService.selectGroupIdsByUserId("100")).thenReturn(List.of());

        Map<String, Object> stats = service.myStats("100");

        assertEquals(0L, stats.get("friendCount"));
        assertEquals(0, stats.get("groupCount"));
    }
}
