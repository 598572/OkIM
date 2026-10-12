package com.xzll.business.repository;

import com.xzll.business.entity.ConversationSettings;
import org.springframework.data.mongodb.repository.MongoRepository;
import org.springframework.stereotype.Repository;

import java.util.List;
import java.util.Optional;

/**
 * 会话设置 Repository
 */
@Repository
public interface ConversationSettingsRepository extends MongoRepository<ConversationSettings, String> {

    /**
     * 查询用户的所有会话设置
     */
    List<ConversationSettings> findByUserId(String userId);

    /**
     * 查询用户某个会话的设置
     */
    Optional<ConversationSettings> findByUserIdAndChatId(String userId, String chatId);

    /**
     * 查询用户所有置顶会话（按置顶时间倒序）
     */
    List<ConversationSettings> findByUserIdAndPinnedTrueOrderByPinnedTimeDesc(String userId);

    /**
     * 查询用户所有免打扰会话
     */
    List<ConversationSettings> findByUserIdAndMutedTrue(String userId);
}
