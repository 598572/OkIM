package com.xzll.business.service.impl;

import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.common.pojo.request.GroupWithdrawMsgAO;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.mockito.junit.jupiter.MockitoSettings;
import org.mockito.quality.Strictness;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Query;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

/**
 * SEC-18 纵深(3c)/SEC-19：群撤回消费端 admin 二次校验——
 * connect 传来的 isAdmin 标志不可信，消费端自查操作者群角色（memberRole：1-群主，2-管理员，
 * 3-普通成员；查询失败/非管理角色 → fail-closed 按普通成员处理）。
 */
@ExtendWith(MockitoExtension.class)
@MockitoSettings(strictness = Strictness.LENIENT)
class GroupWithdrawConsumerAdminValidationTest {

    private static final String GROUP_ID = "g001";
    private static final String MSG_ID = "m001";

    @Mock
    private MongoTemplate mongoTemplate;

    @Mock
    private ImGroupMemberMapper imGroupMemberMapper;

    @Mock
    private RocketMqProducerWrap rocketMqProducerWrap;

    @InjectMocks
    private ImGroupMsgRecordMongoServiceImpl service;

    private GroupWithdrawMsgAO withdrawDto(String operator, Boolean isAdmin) {
        GroupWithdrawMsgAO dto = new GroupWithdrawMsgAO();
        dto.setGroupId(GROUP_ID);
        dto.setMsgId(MSG_ID);
        dto.setFromUserId(operator);
        dto.setIsAdmin(isAdmin);
        return dto;
    }

    private void stubOriginalMsg(String originalFrom) {
        ImGroupMsgRecordMongo msg = new ImGroupMsgRecordMongo();
        msg.setMsgId(MSG_ID);
        msg.setFromUserId(originalFrom);
        msg.setMsgCreateTime(System.currentTimeMillis() - 30_000L);
        when(mongoTemplate.findOne(any(Query.class), eq(ImGroupMsgRecordMongo.class))).thenReturn(msg);

        com.mongodb.client.result.UpdateResult result = mock(com.mongodb.client.result.UpdateResult.class);
        when(result.getModifiedCount()).thenReturn(1L);
        // lenient：拒绝路径用例不触达 updateFirst（strict-stubs 兼容）
        org.mockito.Mockito.lenient().when(mongoTemplate.updateFirst(any(Query.class),
                any(org.springframework.data.mongodb.core.query.Update.class),
                eq(ImGroupMsgRecordMongo.class))).thenReturn(result);
    }

    private ImGroupMember memberWithRole(Integer role) {
        ImGroupMember member = new ImGroupMember();
        member.setGroupId(GROUP_ID);
        member.setUserId("999");
        member.setMemberRole(role);
        return member;
    }

    /** 伪装 admin（isAdmin=true 但 DB role=普通成员）撤他人消息 → 拒绝 */
    @Test
    void sec18c_forgedAdminFlagRejectedByRoleCheck() {
        stubOriginalMsg("111");
        when(imGroupMemberMapper.selectOne(any())).thenReturn(memberWithRole(3));

        assertFalse(service.updateGroupMsgWithdrawStatus(withdrawDto("999", true)));
    }

    /** 真实管理员（role=2）凭 isAdmin 标志撤他人消息 → 通过 */
    @Test
    void sec18c_realAdminWithdrawAllowed() {
        stubOriginalMsg("111");
        when(imGroupMemberMapper.selectOne(any())).thenReturn(memberWithRole(2));

        assertTrue(service.updateGroupMsgWithdrawStatus(withdrawDto("999", true)));
    }

    /** 群主（role=1）同样允许 */
    @Test
    void sec18c_ownerWithdrawAllowed() {
        stubOriginalMsg("111");
        when(imGroupMemberMapper.selectOne(any())).thenReturn(memberWithRole(1));

        assertTrue(service.updateGroupMsgWithdrawStatus(withdrawDto("999", true)));
    }

    /** 角色查询异常 → fail-closed：isAdmin 不被采信，按普通成员校验（非发送者→拒） */
    @Test
    void sec18c_roleQueryFailureFailsClosed() {
        stubOriginalMsg("111");
        when(imGroupMemberMapper.selectOne(any())).thenThrow(new RuntimeException("db down"));

        assertFalse(service.updateGroupMsgWithdrawStatus(withdrawDto("999", true)));
    }

    /** 普通成员（isAdmin=false）撤自己消息 → 通过（回归守卫） */
    @Test
    void sec18c_memberWithdrawOwnMessageAllowed() {
        stubOriginalMsg("999");

        assertTrue(service.updateGroupMsgWithdrawStatus(withdrawDto("999", false)));
    }

    /** 普通成员（isAdmin=false）撤他人消息 → 拒绝（既有校验回归守卫） */
    @Test
    void sec18c_memberWithdrawOtherRejected() {
        stubOriginalMsg("111");

        assertFalse(service.updateGroupMsgWithdrawStatus(withdrawDto("999", false)));
    }
}
