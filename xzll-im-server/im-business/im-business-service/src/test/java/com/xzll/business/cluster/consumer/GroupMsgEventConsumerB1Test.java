package com.xzll.business.cluster.consumer;

import cn.hutool.json.JSONUtil;
import com.xzll.business.exception.MsgPersistFailedException;
import com.xzll.business.mapper.ImGroupMapper;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.service.ImGroupMsgRecordService;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.pojo.request.GroupAckMsgAO;
import com.xzll.common.pojo.request.GroupSendMsgAO;
import com.xzll.common.rocketmq.ClusterEvent;
import com.baomidou.mybatisplus.core.conditions.Wrapper;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.mockito.junit.jupiter.MockitoSettings;
import org.mockito.quality.Strictness;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertDoesNotThrow;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.when;

/**
 * ch08批B1(R01)：群消费保存/更新失败必须抛异常转 SUSPEND 重试，禁止忽略返回值静默丢消息。
 */
@ExtendWith(MockitoExtension.class)
@MockitoSettings(strictness = Strictness.LENIENT)
class GroupMsgEventConsumerB1Test {

    @Mock
    private ImGroupMsgRecordService imGroupMsgRecordService;

    @Mock
    private ImGroupMapper imGroupMapper;

    @Mock
    private ImGroupMemberMapper imGroupMemberMapper;

    @InjectMocks
    private GroupMsgEventConsumer consumer;

    private ClusterEvent event(int type, Object ao) {
        ClusterEvent e = new ClusterEvent();
        e.setClusterEventType(type);
        e.setData(JSONUtil.toJsonStr(ao));
        return e;
    }

    private void givenValidGroupAndMember() {
        when(imGroupMapper.selectOne(any(Wrapper.class))).thenReturn(new com.xzll.business.entity.mysql.ImGroup());
        when(imGroupMemberMapper.selectOne(any(Wrapper.class))).thenReturn(new com.xzll.business.entity.mysql.ImGroupMember());
    }

    private GroupSendMsgAO sendAo() {
        GroupSendMsgAO ao = new GroupSendMsgAO();
        ao.setGroupId("g1");
        ao.setMsgId("100");
        ao.setChatId("c1");
        ao.setFromUserId("u1");
        ao.setMsgCreateTime(1000L);
        return ao;
    }

    @Test
    void groupSend_saveFailed_throws_forSuspendRetry() {
        givenValidGroupAndMember();
        when(imGroupMsgRecordService.saveGroupMsg(any())).thenReturn(com.xzll.business.service.C2CSaveResult.FAILED);

        ClusterEvent ev = event(ImConstant.ClusterEventTypeConstant.GROUP_SEND_MSG, sendAo());

        // R01：保存失败不得静默吞掉（顺序消费包装器捕获后转 SUSPEND_CURRENT_QUEUE_A_MOMENT 重试）
        assertThrows(MsgPersistFailedException.class, () -> consumer.handleEvent("t", ev));
    }

    @Test
    void groupSend_saveSuccess_noThrow() {
        givenValidGroupAndMember();
        when(imGroupMsgRecordService.saveGroupMsg(any())).thenReturn(com.xzll.business.service.C2CSaveResult.INSERTED);

        ClusterEvent ev = event(ImConstant.ClusterEventTypeConstant.GROUP_SEND_MSG, sendAo());

        assertDoesNotThrow(() -> consumer.handleEvent("t", ev));
    }

    @Test
    void groupAck_updateFailed_permanentRejection_logsOnly_noThrow() {
        // ch08批B1审查(P1-4)：群 ACK/撤回更新返回 false 含业务性永久拒绝（超时撤回/非本人/消息不存在），
        // 抛异常会挂死顺序队列——降级为 log.error 不抛（语义变更后同步修正本用例）
        GroupAckMsgAO ao = new GroupAckMsgAO();
        ao.setGroupId("g1");
        ao.setUserId("u1");
        ao.setMsgIds(List.of("100"));
        ao.setMsgStatus(3);
        when(imGroupMsgRecordService.updateGroupMsgAckStatus(any())).thenReturn(false);

        ClusterEvent ev = event(ImConstant.ClusterEventTypeConstant.GROUP_ACK_MSG, ao);

        assertDoesNotThrow(() -> consumer.handleEvent("t", ev));
    }
}
