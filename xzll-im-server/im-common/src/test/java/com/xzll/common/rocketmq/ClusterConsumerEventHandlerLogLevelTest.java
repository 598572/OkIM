package com.xzll.common.rocketmq;

import org.apache.logging.log4j.Level;
import org.apache.logging.log4j.core.LogEvent;
import org.apache.logging.log4j.core.appender.AbstractAppender;
import org.apache.logging.log4j.core.config.Property;
import org.apache.logging.log4j.core.LoggerContext;
import org.apache.logging.log4j.core.config.LoggerConfig;
import org.apache.rocketmq.common.message.MessageExt;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * ch08批A(P01)：消费模板热路径日志降级回归守卫。
 * INFO 级别不得输出完整 body；DEBUG 级别必须保留 body 便于排查。
 */
class ClusterConsumerEventHandlerLogLevelTest {

	private static final String BODY_MARK = "BODY-SENTINEL-8f3c";

	private LoggerContext ctx;
	private Level originalLevel;
	private CapturingAppender appender;
	private ClusterConsumerEventHandler handler;

	@BeforeEach
	void setUp() {
		ctx = (LoggerContext) org.apache.logging.log4j.LogManager.getContext(false);
		org.apache.logging.log4j.core.Logger log4jLogger = ctx.getLogger(ClusterConsumerEventHandler.class.getName());
		originalLevel = log4jLogger.getLevel();

		appender = new CapturingAppender();
		appender.start();
		log4jLogger.addAppender(appender);
		log4jLogger.setLevel(Level.INFO);

		handler = new ClusterConsumerEventHandler((topic, event) -> {
		});
	}

	@AfterEach
	void tearDown() {
		org.apache.logging.log4j.core.Logger log4jLogger = ctx.getLogger(ClusterConsumerEventHandler.class.getName());
		log4jLogger.removeAppender(appender);
		log4jLogger.setLevel(originalLevel);
		appender.stop();
	}

	@Test
	void infoLevelMustNotLogBody() {
		handler.messageHandle(buildMessage());

		// 正常消费路径在 INFO 水位应完全静默（含 body 的开始日志已降 DEBUG）
		for (LogEvent event : appender.events) {
			assertFalse(event.getMessage().getFormattedMessage().contains(BODY_MARK),
					"INFO 级别不得输出完整 body");
		}
	}

	@Test
	void debugLevelMustKeepBody() {
		ctx.getLogger(ClusterConsumerEventHandler.class.getName()).setLevel(Level.DEBUG);
		handler.messageHandle(buildMessage());

		assertTrue(appender.events.stream().anyMatch(e ->
						e.getMessage().getFormattedMessage().contains(BODY_MARK)),
				"DEBUG 级别应保留 body 便于排查");
	}

	private MessageExt buildMessage() {
		MessageExt message = new MessageExt();
		message.setTopic("XZLL-TEST-TOPIC");
		message.setTags("testTag");
		message.setQueueId(0);
		message.setBody(("{\"data\":\"" + BODY_MARK + "\"}").getBytes(StandardCharsets.UTF_8));
		return message;
	}

	private static class CapturingAppender extends AbstractAppender {
		final List<LogEvent> events = new CopyOnWriteArrayList<>();

		CapturingAppender() {
			super("CapturingLogLevelTest", null, null, true, Property.EMPTY_ARRAY);
		}

		@Override
		public void append(LogEvent event) {
			events.add(event.toImmutable());
		}
	}
}
