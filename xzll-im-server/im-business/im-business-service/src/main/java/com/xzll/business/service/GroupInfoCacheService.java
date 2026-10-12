package com.xzll.business.service;

/**
 * 群信息缓存服务（feat-group-permissions 批次4）。
 *
 * 维护 Redis Hash：group:info:{groupId}，目前存全员禁言开关 allMuted。
 * 写入方 im-business（muteAll / 群信息查询 warm）；读取方 im-connect
 * （GroupMsgSendProtoStrategyImpl 发送校验全员禁言）。缓存未命中 fail-open（默认未禁言）。
 */
public interface GroupInfoCacheService {

    /**
     * 写入/更新全员禁言开关。
     *
     * @param groupId  群ID
     * @param allMuted 0-关闭，1-开启
     */
    void upsertAllMuted(String groupId, Integer allMuted);

    /**
     * 读取全员禁言开关。
     *
     * @return 1-开启，0-关闭，null-缓存未命中（fail-open）
     */
    Integer getAllMuted(String groupId);
}
