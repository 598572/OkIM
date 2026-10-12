package com.xzll.common.pojo.request;


import com.xzll.common.pojo.request.base.CommonMsgAO;
import lombok.Getter;
import lombok.Setter;
import lombok.experimental.Accessors;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2022/1/18 17:33:02
 * @Description:
 */
@Setter
@Getter
@Accessors(chain = true)
public class C2CReceivedMsgAckAO extends CommonMsgAO {

    /**
     * 客户端消息ID（UUID，用于客户端关联）
     */
    private String clientMsgId;

    private String fromUserId;

    private String toUserId;

    /**
     * 批量已读，未读消息id 暂时单个已读吧， 批量已读后期规划实现
     */
    private List<String> msgIds;


    /**
     * 消息状态（-1：发送失败，1：到达服务器，2：离线，3：未读，4：已读）
     */
    private Integer msgStatus;

    /**
     * ch08压力：顺序反转修复重发次数预算。批量 ACK 消费遇到 MsgNotInsertedException 时置 1 重发；
     * 再次 miss（消息永不落库的孤儿 ack，如轮次中断/接收端离线残留）不再重发、直接丢弃——
     * 否则每个孤儿 ack 经 RECONSUME_LATER 放大 ~17 次，形成百万级僵尸风暴（2026-09-13 实测）。
     */
    private Integer repairCount;


}
