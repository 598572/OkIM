package com.xzll.common.pojo.request;

import com.xzll.common.pojo.request.base.CommonMsgAO;
import lombok.Getter;
import lombok.Setter;
import lombok.ToString;

/**
 * @Author: hzz
 * @Date: 2026-04-14
 * @Description: 群聊消息撤回 AO (Application Object)
 */
@Setter
@Getter
@ToString(callSuper = true)
public class GroupWithdrawMsgAO extends CommonMsgAO {

    private static final long serialVersionUID = 1L;

    /**
     * 撤回操作人ID（发送者本人或群主/管理员）
     */
    private String fromUserId;

    /**
     * 群ID
     */
    private String groupId;

    /**
     * 撤回标记（1:已撤回）
     */
    private Integer withdrawFlag;

    /**
     * 撤回时间戳
     */
    private Long withdrawTime;

    /**
     * 是否为管理员撤回
     */
    private Boolean isAdmin;
}
