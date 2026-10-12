package com.xzll.business.entity;

import org.springframework.data.annotation.Id;
import org.springframework.data.mongodb.core.index.CompoundIndex;
import org.springframework.data.mongodb.core.mapping.Document;

/**
 * 会话设置实体 - 免打扰 + 置顶
 * 对标微信：单个会话可独立设置免打扰和置顶
 */
@Document(collection = "im_conversation_settings")
@CompoundIndex(name = "user_chat_idx", def = "{'userId': 1, 'chatId': 1}", unique = true)
public class ConversationSettings {

    @Id
    private String id;

    /** 用户ID */
    private String userId;

    /** 会话ID */
    private String chatId;

    /** 是否免打扰（对标微信：消息免打扰） */
    private boolean muted;

    /** 是否置顶（对标微信：置顶聊天） */
    private boolean pinned;

    /** 置顶时间（用于排序） */
    private Long pinnedTime;

    /** 清空聊天记录水位（仅清自己视角；历史查询过滤 msgCreateTime <= 此值 的消息） */
    private Long clearTime;

    private Long createTime;

    private Long updateTime;

    public ConversationSettings() {
        long now = System.currentTimeMillis();
        this.createTime = now;
        this.updateTime = now;
    }

    // ==================== Getters & Setters ====================

    public String getId() {
        return id;
    }

    public void setId(String id) {
        this.id = id;
    }

    public String getUserId() {
        return userId;
    }

    public void setUserId(String userId) {
        this.userId = userId;
    }

    public String getChatId() {
        return chatId;
    }

    public void setChatId(String chatId) {
        this.chatId = chatId;
    }

    public boolean isMuted() {
        return muted;
    }

    public void setMuted(boolean muted) {
        this.muted = muted;
    }

    public boolean isPinned() {
        return pinned;
    }

    public void setPinned(boolean pinned) {
        this.pinned = pinned;
    }

    public Long getPinnedTime() {
        return pinnedTime;
    }

    public void setPinnedTime(Long pinnedTime) {
        this.pinnedTime = pinnedTime;
    }

    public Long getClearTime() {
        return clearTime;
    }

    public void setClearTime(Long clearTime) {
        this.clearTime = clearTime;
    }

    public Long getCreateTime() {
        return createTime;
    }

    public void setCreateTime(Long createTime) {
        this.createTime = createTime;
    }

    public Long getUpdateTime() {
        return updateTime;
    }

    public void setUpdateTime(Long updateTime) {
        this.updateTime = updateTime;
    }
}
