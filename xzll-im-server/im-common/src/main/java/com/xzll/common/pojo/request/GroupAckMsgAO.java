package com.xzll.common.pojo.request;

import com.xzll.common.pojo.request.base.CommonMsgAO;
import lombok.Getter;
import lombok.Setter;
import lombok.ToString;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026-04-14
 * @Description: 群聊消息ACK AO (Application Object)
 */
@Setter
@Getter
@ToString(callSuper = true)
public class GroupAckMsgAO extends CommonMsgAO {

    private static final long serialVersionUID = 1L;

    /**
     * 确认人ID
     */
    private String userId;

    /**
     * 群ID
     */
    private String groupId;

    /**
     * 消息状态（3:未读，4:已读）
     */
    private Integer msgStatus;

    /**
     * 批量已读消息ID列表（预留，暂单个已读）
     */
    private List<String> msgIds;
}
