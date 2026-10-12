package com.xzll.common.pojo.response;

import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * @Author: hzz
 * @Date: 2024/09/17
 * @Description: 好友信息响应
 */
@Data
public class FriendInfoVO implements Serializable {

    private static final long serialVersionUID = 1L;

    /**
     * 好友用户ID
     */
    private String friendId;

    /**
     * 好友用户名
     */
    private String friendName;

    /**
     * 好友全称
     */
    private String friendFullName;

    /**
     * 好友备注
     */
    private String remark;

    /**
     * 好友头像
     */
    private String friendAvatar;

    /**
     * 好友性别：0-女，1-男，-1-未知
     */
    private Integer friendSex;

    /**
     * 好友个性签名
     */
    private String personSign;

    /**
     * 好友手动状态最终展示值 0在线/1忙碌/2睡觉/3追剧中/4学习中/5离线
     * （服务端按展示优先级定调：手动非默认优先，默认按连接判定，连接离线=5）
     */
    private Integer userStatus;

    /**
     * 是否在线（按登录路由判定）
     */
    private Boolean online;

    /**
     * 是否拉黑：false-未拉黑，true-已拉黑
     */
    private Boolean blackFlag;

    /**
     * 成为好友时间
     */
    private LocalDateTime createTime;

}
