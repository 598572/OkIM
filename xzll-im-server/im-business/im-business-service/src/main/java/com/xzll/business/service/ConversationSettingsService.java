package com.xzll.business.service;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.xzll.business.entity.ConversationSettings;
import com.xzll.business.entity.mysql.ImPersonalChatOpt;
import com.xzll.business.mapper.ImPersonalChatOptMapper;
import com.xzll.business.repository.ConversationSettingsRepository;
import com.xzll.common.constant.ImConstant;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.util.List;
import java.util.Map;
import java.util.function.Consumer;
import java.util.stream.Collectors;

/**
 * 会话设置 Service - 免打扰 + 置顶
 * 对标微信：单个会话可独立设置免打扰和置顶
 *
 * 落库回归 MySQL im_chat_user_opt（原设计）：置顶=to_top、免打扰=un_show，
 * 会话列表排序(sortChatListWithTopPriority)/过滤直接读这两个字段。
 * 早期 ccad226 曾把写入挪到 Mongo im_conversation_settings 但没接上列表读，
 * 导致置顶/免打扰刷新后丢失——现改回 MySQL。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class ConversationSettingsService {

    private final ConversationSettingsRepository conversationSettingsRepository;
    private final ImPersonalChatOptMapper imPersonalChatOptMapper;

    /**
     * 设置免打扰：写 MySQL im_chat_user_opt.un_show
     */
    public ConversationSettings updateMute(String userId, String chatId, boolean muted) {
        Integer value = muted ? ImConstant.CommonConstant.YES : ImConstant.CommonConstant.NO;
        upsertPersonalChatOpt(userId, chatId, opt -> opt.setMute(value));
        log.info("会话免打扰已落MySQL: userId={}, chatId={}, mute={}", userId, chatId, value);
        return buildResponse(userId, chatId, false, muted);
    }

    /**
     * 设置置顶：写 MySQL im_chat_user_opt.to_top
     */
    public ConversationSettings updatePin(String userId, String chatId, boolean pinned) {
        Integer value = pinned ? ImConstant.CommonConstant.YES : ImConstant.CommonConstant.NO;
        upsertPersonalChatOpt(userId, chatId, opt -> opt.setToTop(value));
        log.info("会话置顶已落MySQL: userId={}, chatId={}, to_top={}", userId, chatId, value);
        return buildResponse(userId, chatId, pinned, false);
    }

    /**
     * 获取用户所有会话设置
     */
    public List<ConversationSettings> getSettings(String userId) {
        return conversationSettingsRepository.findByUserId(userId);
    }

    /**
     * 清空聊天记录（走查 7 轮，仅清自己视角）：
     * 记录用户级清除水位 clearTime，历史查询只返回 msgCreateTime > clearTime 的消息。
     */
    public ConversationSettings clearHistory(String userId, String chatId) {
        ConversationSettings settings = conversationSettingsRepository
                .findByUserIdAndChatId(userId, chatId)
                .orElseGet(() -> {
                    ConversationSettings created = new ConversationSettings();
                    created.setUserId(userId);
                    created.setChatId(chatId);
                    return created;
                });
        settings.setClearTime(System.currentTimeMillis());
        settings.setUpdateTime(System.currentTimeMillis());
        ConversationSettings saved = conversationSettingsRepository.save(settings);
        log.info("清空聊天记录水位已落库: userId={}, chatId={}, clearTime={}", userId, chatId, saved.getClearTime());
        return saved;
    }

    /**
     * 查询用户对某会话的清除水位（未清空返回 null）
     */
    public Long getClearTime(String userId, String chatId) {
        return conversationSettingsRepository.findByUserIdAndChatId(userId, chatId)
                .map(ConversationSettings::getClearTime)
                .orElse(null);
    }

    /**
     * 获取用户所有会话设置（Map形式，key=chatId）
     */
    public Map<String, ConversationSettings> getSettingsMap(String userId) {
        return getSettings(userId).stream()
                .collect(Collectors.toMap(ConversationSettings::getChatId, s -> s, (a, b) -> a));
    }

    /**
     * 获取置顶会话列表
     */
    public List<ConversationSettings> getPinnedSettings(String userId) {
        return conversationSettingsRepository.findByUserIdAndPinnedTrueOrderByPinnedTimeDesc(userId);
    }

    /**
     * 判断会话是否免打扰
     */
    public boolean isMuted(String userId, String chatId) {
        // 读 MySQL im_chat_user_opt.mute（免打扰真正的来源；Mongo 已不再写）
        ImPersonalChatOpt opt = imPersonalChatOptMapper.selectOne(
                new QueryWrapper<ImPersonalChatOpt>()
                        .eq("user_id", userId)
                        .eq("chat_id", chatId));
        return opt != null && ImConstant.CommonConstant.YES.equals(opt.getMute());
    }

    /**
     * 判断会话是否置顶
     */
    public boolean isPinned(String userId, String chatId) {
        return conversationSettingsRepository.findByUserIdAndChatId(userId, chatId)
                .map(ConversationSettings::isPinned)
                .orElse(false);
    }

    /**
     * upsert MySQL im_chat_user_opt（按 user_id + chat_id 定位）
     */
    private void upsertPersonalChatOpt(String userId, String chatId, Consumer<ImPersonalChatOpt> setter) {
        ImPersonalChatOpt opt = imPersonalChatOptMapper.selectOne(
                new QueryWrapper<ImPersonalChatOpt>()
                        .eq("user_id", userId)
                        .eq("chat_id", chatId));
        if (opt == null) {
            opt = new ImPersonalChatOpt();
            opt.setUserId(userId);
            opt.setChatId(chatId);
            // 新行补默认值，避免 NOT NULL 列插入失败
            opt.setToTop(ImConstant.CommonConstant.NO);
            opt.setUnShow(ImConstant.CommonConstant.NO);
            opt.setMute(ImConstant.CommonConstant.NO);
            opt.setUnReadCount(0);
            opt.setDelChat(ImConstant.CommonConstant.NO);
            setter.accept(opt);
            imPersonalChatOptMapper.insert(opt);
        } else {
            setter.accept(opt);
            imPersonalChatOptMapper.updateById(opt);
        }
    }

    /**
     * 构造 API 响应对象（仅供响应回参，不再落 Mongo）
     */
    private ConversationSettings buildResponse(String userId, String chatId, boolean pinned, boolean muted) {
        ConversationSettings resp = new ConversationSettings();
        resp.setUserId(userId);
        resp.setChatId(chatId);
        resp.setPinned(pinned);
        resp.setMuted(muted);
        resp.setUpdateTime(System.currentTimeMillis());
        return resp;
    }
}
