package com.xzll.business.service.impl;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper;
import com.xzll.business.entity.mysql.ImMsgFavorite;
import com.xzll.business.mapper.ImMsgFavoriteMapper;
import com.xzll.business.service.MsgFavoriteService;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.util.*;

/**
 * @Author: xiaomei (AI)
 * @Date: 2026/04/15
 * @Description: 消息收藏服务实现
 */
@Service
@Slf4j
public class MsgFavoriteServiceImpl implements MsgFavoriteService {

    @Autowired
    private ImMsgFavoriteMapper msgFavoriteMapper;

    @Override
    public boolean addFavorite(String userId, String msgId, String fromUserId, String toUserId,
                               String chatId, Integer msgType, String msgContent, String groupId) {
        // 检查是否已收藏（避免重复）
        LambdaQueryWrapper<ImMsgFavorite> checkWrapper = new LambdaQueryWrapper<>();
        checkWrapper.eq(ImMsgFavorite::getUserId, userId)
                .eq(ImMsgFavorite::getMsgId, msgId)
                .eq(ImMsgFavorite::getDelFlag, 0);
        Long count = msgFavoriteMapper.selectCount(checkWrapper);
        if (count != null && count > 0) {
            log.info("消息已被收藏，跳过: userId={}, msgId={}", userId, msgId);
            return true;
        }

        // 检查是否存在已删除的记录（复用）
        LambdaQueryWrapper<ImMsgFavorite> deletedWrapper = new LambdaQueryWrapper<>();
        deletedWrapper.eq(ImMsgFavorite::getUserId, userId)
                .eq(ImMsgFavorite::getMsgId, msgId)
                .eq(ImMsgFavorite::getDelFlag, 1);
        ImMsgFavorite deleted = msgFavoriteMapper.selectOne(deletedWrapper);

        if (deleted != null) {
            // 恢复已删除的记录
            LambdaUpdateWrapper<ImMsgFavorite> updateWrapper = new LambdaUpdateWrapper<>();
            updateWrapper.eq(ImMsgFavorite::getId, deleted.getId())
                    .set(ImMsgFavorite::getDelFlag, 0)
                    .set(ImMsgFavorite::getMsgContent, msgContent)
                    .set(ImMsgFavorite::getMsgType, msgType)
                    .set(ImMsgFavorite::getFromUserId, fromUserId)
                    .set(ImMsgFavorite::getToUserId, toUserId)
                    .set(ImMsgFavorite::getChatId, chatId)
                    .set(ImMsgFavorite::getGroupId, groupId)
                    .set(ImMsgFavorite::getUpdateTime, LocalDateTime.now());
            return msgFavoriteMapper.update(null, updateWrapper) > 0;
        }

        // 新增收藏记录
        ImMsgFavorite favorite = new ImMsgFavorite();
        favorite.setUserId(userId);
        favorite.setMsgId(msgId);
        favorite.setFromUserId(fromUserId);
        favorite.setToUserId(toUserId);
        favorite.setChatId(chatId);
        favorite.setMsgType(msgType);
        favorite.setMsgContent(msgContent);
        favorite.setGroupId(groupId);
        favorite.setCreateTime(LocalDateTime.now());
        favorite.setUpdateTime(LocalDateTime.now());
        favorite.setDelFlag(0);

        return msgFavoriteMapper.insert(favorite) > 0;
    }

    @Override
    public boolean removeFavorite(String userId, String msgId) {
        // 逻辑删除
        LambdaUpdateWrapper<ImMsgFavorite> updateWrapper = new LambdaUpdateWrapper<>();
        updateWrapper.eq(ImMsgFavorite::getUserId, userId)
                .eq(ImMsgFavorite::getMsgId, msgId)
                .eq(ImMsgFavorite::getDelFlag, 0)
                .set(ImMsgFavorite::getDelFlag, 1)
                .set(ImMsgFavorite::getUpdateTime, LocalDateTime.now());
        return msgFavoriteMapper.update(null, updateWrapper) > 0;
    }

    @Override
    public Map<String, Object> getFavoriteList(String userId, Long lastId, Integer pageSize) {
        if (pageSize == null || pageSize <= 0) {
            pageSize = 50;
        }
        if (pageSize > 100) {
            pageSize = 100;
        }

        LambdaQueryWrapper<ImMsgFavorite> queryWrapper = new LambdaQueryWrapper<>();
        queryWrapper.eq(ImMsgFavorite::getUserId, userId)
                .eq(ImMsgFavorite::getDelFlag, 0);

        // 游标分页：基于ID倒序
        if (lastId != null && lastId > 0) {
            queryWrapper.lt(ImMsgFavorite::getId, lastId);
        }

        queryWrapper.orderByDesc(ImMsgFavorite::getId)
                .last("LIMIT " + (pageSize + 1)); // 多查一条判断是否有更多

        List<ImMsgFavorite> favorites = msgFavoriteMapper.selectList(queryWrapper);

        boolean hasMore = favorites.size() > pageSize;
        if (hasMore) {
            favorites = favorites.subList(0, pageSize);
        }

        Map<String, Object> result = new HashMap<>();
        // 稳定契约：元素字段与客户端 ChatMessage 可映射（msgType 对应客户端 type）
        List<Map<String, Object>> list = new ArrayList<>(favorites.size());
        for (ImMsgFavorite f : favorites) {
            Map<String, Object> item = new LinkedHashMap<>();
            item.put("msgId", f.getMsgId());
            item.put("fromUserId", f.getFromUserId());
            item.put("toUserId", f.getToUserId());
            item.put("chatId", f.getChatId());
            item.put("msgType", f.getMsgType());
            item.put("msgContent", f.getMsgContent());
            item.put("groupId", f.getGroupId());
            item.put("createTime", f.getCreateTime() != null ? f.getCreateTime().toString() : null);
            list.add(item);
        }
        result.put("list", list);
        result.put("hasMore", hasMore);
        result.put("pageSize", pageSize);

        if (!favorites.isEmpty()) {
            result.put("lastId", favorites.get(favorites.size() - 1).getId());
        }

        return result;
    }

    @Override
    public boolean isFavorite(String userId, String msgId) {
        LambdaQueryWrapper<ImMsgFavorite> queryWrapper = new LambdaQueryWrapper<>();
        queryWrapper.eq(ImMsgFavorite::getUserId, userId)
                .eq(ImMsgFavorite::getMsgId, msgId)
                .eq(ImMsgFavorite::getDelFlag, 0);
        return msgFavoriteMapper.selectCount(queryWrapper) > 0;
    }
}
