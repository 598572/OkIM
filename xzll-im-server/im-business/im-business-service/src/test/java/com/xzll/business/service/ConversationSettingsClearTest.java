package com.xzll.business.service;

import com.xzll.business.entity.ConversationSettings;
import com.xzll.business.mapper.ImPersonalChatOptMapper;
import com.xzll.business.repository.ConversationSettingsRepository;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.util.Optional;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.when;

/**
 * 清空聊天记录水位单测（走查 7 轮：仅清自己视角，历史查询过滤旧消息）
 */
@ExtendWith(MockitoExtension.class)
class ConversationSettingsClearTest {

    @Mock
    private ConversationSettingsRepository repository;

    @Mock
    private ImPersonalChatOptMapper imPersonalChatOptMapper;

    @InjectMocks
    private ConversationSettingsService service;

    @Test
    void clearHistory_existingSettings_updatesClearTime() {
        ConversationSettings existing = new ConversationSettings();
        existing.setUserId("u1");
        existing.setChatId("c1");
        when(repository.findByUserIdAndChatId("u1", "c1")).thenReturn(Optional.of(existing));
        when(repository.save(any())).thenAnswer(inv -> inv.getArgument(0));

        ConversationSettings saved = service.clearHistory("u1", "c1");

        assertNotNull(saved.getClearTime());
    }

    @Test
    void clearHistory_noSettings_createsNewDoc() {
        when(repository.findByUserIdAndChatId("u1", "c1")).thenReturn(Optional.empty());
        when(repository.save(any())).thenAnswer(inv -> inv.getArgument(0));

        ConversationSettings saved = service.clearHistory("u1", "c1");

        assertEquals("u1", saved.getUserId());
        assertEquals("c1", saved.getChatId());
        assertNotNull(saved.getClearTime());
    }

    @Test
    void getClearTime_none_returnsNull() {
        when(repository.findByUserIdAndChatId("u1", "c1")).thenReturn(Optional.empty());
        assertNull(service.getClearTime("u1", "c1"));
    }

    @Test
    void getClearTime_settingsWithoutClear_returnsNull() {
        ConversationSettings existing = new ConversationSettings();
        when(repository.findByUserIdAndChatId("u1", "c1")).thenReturn(Optional.of(existing));
        assertNull(service.getClearTime("u1", "c1"));
    }
}
