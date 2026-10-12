package com.xzll.business.dto.response;

import lombok.Data;

/**
 * @Author: hzz
 * @Date: 2026-08-20
 * @Description: 群广场推荐群 DTO（ch7 D4）
 */
@Data
public class PlazaGroupDTO {

    /**
     * 群组ID
     */
    private String groupId;

    /**
     * 群名称
     */
    private String groupName;

    /**
     * 成员数
     */
    private Integer memberCount;

    /**
     * 分类：city-同城群组 / interest-兴趣圈子
     */
    private String category;

    /**
     * 在线人数（预留字段：在线统计暂未接入，恒为 0；客户端 0 时不展示）
     */
    private Integer onlineCount;

    /**
     * 当前用户是否已加入
     */
    private Boolean joined;

    /**
     * 群头像 URL（im_group.group_avatar；为空时客户端用默认占位）
     */
    private String icon;
}
