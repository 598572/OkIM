package com.xzll.auth.service.impl;

import com.xzll.auth.constant.AuthConstant;
import com.xzll.auth.domain.UserDTO;
import com.xzll.auth.mapper.ImUserMapper;
import com.xzll.common.pojo.entity.ImUserDO;
import com.xzll.common.util.msgId.SnowflakeIdService;
import org.apache.logging.log4j.Level;
import org.apache.logging.log4j.core.LogEvent;
import org.apache.logging.log4j.core.LoggerContext;
import org.apache.logging.log4j.core.appender.AbstractAppender;
import org.apache.logging.log4j.core.config.Property;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.security.crypto.password.PasswordEncoder;

import java.util.regex.Pattern;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

/**
 * 注册路径日志脱敏单测（pressure-test-data-api-v1）。
 * 旧实现 :154/:157 把 ImUserDO/UserDTO 整对象 JSON 落日志（含 BCrypt hash、
 * 明文密码、验证码）——修复后成功/失败两路径都不得泄漏。
 * 纯 Mockito + log4j2 内存 Appender，无 Spring 上下文、无 DB。
 */
class UserServiceImplRegisterLogTest {

    private static final String PASSWORD = "Secret1abc";
    private static final String VERIFY_CODE = "886754";
    private static final String FAKE_HASH = "$2a$10$mockedhashmockedhashmockedhashmockedhashmockedhashm";

    private ImUserMapper mapper;
    private UserServiceImpl service;
    private CaptureAppender appender;
    private LoggerContext ctx;
    private org.apache.logging.log4j.core.Logger logger;

    @BeforeEach
    void setUp() {
        mapper = mock(ImUserMapper.class);
        PasswordEncoder encoder = mock(PasswordEncoder.class);
        when(encoder.encode(any())).thenReturn(FAKE_HASH);
        SnowflakeIdService snowflake = mock(SnowflakeIdService.class);
        when(snowflake.generateCompactUserId()).thenReturn("3402552576");

        service = new UserServiceImpl();
        org.springframework.test.util.ReflectionTestUtils.setField(service, "passwordEncoder", encoder);
        org.springframework.test.util.ReflectionTestUtils.setField(service, "imUserMapper", mapper);
        org.springframework.test.util.ReflectionTestUtils.setField(service, "snowflakeIdService", snowflake);

        ctx = LoggerContext.getContext(false);
        appender = new CaptureAppender("register-log-capture");
        appender.start();
        logger = ctx.getLogger(UserServiceImpl.class.getName());
        logger.addAppender(appender);
        logger.setLevel(Level.DEBUG);
    }

    @AfterEach
    void tearDown() {
        logger.removeAppender(appender);
        appender.stop();
    }

    private UserDTO dto() {
        UserDTO dto = new UserDTO();
        dto.setUserName("ch08_log");
        dto.setPassword(PASSWORD);
        dto.setPhone("13800000010");
        dto.setVerifyCode(VERIFY_CODE);
        return dto;
    }

    @Test
    void successLogContainsNoSecrets() {
        when(mapper.exists(any())).thenReturn(false);
        when(mapper.insert(any(ImUserDO.class))).thenReturn(1);

        assertTrue(service.registerUser(dto()));

        String all = appender.allText();
        assertNotNull(all);
        // 明文密码 / 验证码 / BCrypt hash 均不得出现
        assertFalse(all.contains(PASSWORD), "日志不得含明文密码");
        assertFalse(all.contains(VERIFY_CODE), "日志不得含验证码");
        assertFalse(all.contains(FAKE_HASH), "日志不得含密码 hash");
        assertFalse(Pattern.compile("\\$2[ab]\\$").matcher(all).find(), "日志不得含 BCrypt 形态字符串");
        // 业务 userId 仍可追回（username 非秘密但也非必需；成功路径只记 row+userId）
        assertTrue(all.contains("3402552576"), () -> "captured logs: " + all);
    }

    @Test
    void failureLogContainsNoSecrets() {
        when(mapper.exists(any())).thenReturn(false);
        when(mapper.insert(any(ImUserDO.class))).thenThrow(new IllegalStateException("db down"));

        assertThrows(IllegalStateException.class, () -> service.registerUser(dto()));

        String all = appender.allText();
        assertFalse(all.contains(PASSWORD), "失败路径日志不得含明文密码");
        assertFalse(all.contains(VERIFY_CODE), "失败路径日志不得含验证码");
        assertFalse(all.contains(FAKE_HASH));
        assertTrue(all.contains("ch08_log"));
    }

    @Test
    void duplicateUsernameFailsBeforeInsert() {
        when(mapper.exists(any())).thenReturn(true); // 用户名已存在
        assertThrows(IllegalArgumentException.class, () -> service.registerUser(dto()));
        String all = appender.allText();
        assertFalse(all.contains(PASSWORD));
        assertTrue(all.contains("ch08_log"));
    }

    @Test
    void businessBehaviorUnchanged() {
        // 行为契约保持：成功=true 且落库对象带 BCrypt 与雪花 userId（默认值逻辑未动）
        when(mapper.exists(any())).thenReturn(false);
        when(mapper.insert(any(ImUserDO.class))).thenReturn(1);

        boolean ok = service.registerUser(dto());
        assertTrue(ok);

        ArgumentCaptor<ImUserDO> captor = ArgumentCaptor.forClass(ImUserDO.class);
        org.mockito.Mockito.verify(mapper).insert(captor.capture());
        ImUserDO saved = captor.getValue();
        assertEquals("3402552576", saved.getUserId());
        assertEquals(FAKE_HASH, saved.getPassword());
        assertEquals(AuthConstant.DEFAULT_SEX, saved.getSex());
        assertEquals(AuthConstant.DEFAULT_REGISTER_TERMINAL_TYPE, saved.getRegisterTerminalType());
        assertNotNull(saved.getRegisterTime());
    }

    /** 内存捕获 appender（忽略大小写过滤，全量收文本）。 */
    private static class CaptureAppender extends AbstractAppender {
        private final StringBuilder buffer = new StringBuilder();

        CaptureAppender(String name) {
            super(name, null, null, true, Property.EMPTY_ARRAY);
        }

        @Override
        public void append(LogEvent event) {
            buffer.append(event.getMessage().getFormattedMessage()).append('\n');
            if (event.getThrown() != null) {
                buffer.append(event.getThrown().toString()).append('\n');
            }
        }

        String allText() {
            return buffer.toString();
        }
    }
}
