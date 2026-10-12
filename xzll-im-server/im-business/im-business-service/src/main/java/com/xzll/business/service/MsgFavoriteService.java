package com.xzll.business.service;

import com.xzll.business.entity.mysql.ImMsgFavorite;

import java.util.List;
import java.util.Map;

/**
 * @Author: xiaomei (AI)
 * @Date: 2026/04/15
 * @Description: 消息收藏服务接口
 */
public interface MsgFavoriteService {

    /**
     * 添加收藏
     *
     * @param userId    用户ID
     * @param msgId     消息ID
     * @param fromUserId 消息发送者
     * @param toUserId   消息接收者/群ID
     * @param chatId     会话ID
     * @param msgType    消息类型
     * @param msgContent 消息内容
     * @param groupId    群组ID（可选）
     * @return 是否成功
     */
    boolean addFavorite(String userId, String msgId, String fromUserId, String toUserId,
                        String chatId, Integer msgType, String msgContent, String groupId);

    /**
     * 取消收藏
     *
     * @param userId 用户ID
     * @param msgId  消息ID
     * @return 是否成功
     */
    boolean removeFavorite(String userId, String msgId);

    /**
     * 查询收藏列表（分页）
     *
     * @param userId   用户ID
     * @param lastId   上一页最后一条记录ID（游标分页，首次传null）
     * @param pageSize 每页条数
     * @return 收藏列表 + 分页信息
     */
    Map<String, Object> getFavoriteList(String userId, Long lastId, Integer pageSize);

    /**
     * 检查消息是否已收藏
     *
     * @param userId 用户ID
     * @param msgId  消息ID
     * @return 是否已收藏
     */
    boolean isFavorite(String userId, String msgId);
}
