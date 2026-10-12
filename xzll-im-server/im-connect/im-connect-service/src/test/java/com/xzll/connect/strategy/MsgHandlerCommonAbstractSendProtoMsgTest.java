package com.xzll.connect.strategy;

import io.netty.channel.embedded.EmbeddedChannel;
import org.apache.logging.log4j.Level;
import org.apache.logging.log4j.core.LogEvent;
import org.apache.logging.log4j.core.LoggerContext;
import org.apache.logging.log4j.core.appender.AbstractAppender;
import org.apache.logging.log4j.core.config.Property;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.nio.charset.StandardCharsets;
import java.util.concurrent.CopyOnWriteArrayList;

import static org.junit.jupiter.api.Assertions.assertDoesNotThrow;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * ch08批A(P01/P2-7)：sendProtoMsg 写结果监听守卫。
 * 成功走 DEBUG、失败必须走 ERROR（带 cause），且监听回调不得向调用方抛异常。
 */
class MsgHandlerCommonAbstractSendProtoMsgTest {

	private LoggerContext ctx;
	private Level originalLevel;
	private CapturingAppender appender;
	private MsgHandlerCommonAbstract handler;

	@BeforeEach
	void setUp() {
		ctx = (LoggerContext) org.apache.logging.log4j.LogManager.getContext(false);
		org.apache.logging.log4j.core.Logger log4jLogger = ctx.getLogger(MsgHandlerCommonAbstract.class.getName());
		originalLevel = log4jLogger.getLevel();

		appender = new CapturingAppender();
		appender.start();
		log4jLogger.addAppender(appender);
		log4jLogger.setLevel(Level.DEBUG);

		handler = new MsgHandlerCommonAbstract() {
		};
	}

	@AfterEach
	void tearDown() {
		org.apache.logging.log4j.core.Logger log4jLogger = ctx.getLogger(MsgHandlerCommonAbstract.class.getName());
		log4jLogger.removeAppender(appender);
		log4jLogger.setLevel(originalLevel);
		appender.stop();
	}

	@Test
	void closedChannelMustLogErrorWithoutThrowing() {
		EmbeddedChannel channel = new EmbeddedChannel();
		channel.finish(); // 关闭写出，writeAndFlush 必然失败
		channel.close().syncUninterruptibly();

		assertDoesNotThrow(() -> handler.sendProtoMsg("[测试]", channel, "payload".getBytes(StandardCharsets.UTF_8)));
		// EmbeddedChannel 的 listener 在任务队列里同步执行
		channel.runPendingTasks();

		assertTrue(appender.events.stream().anyMatch(e ->
						e.getLevel() == Level.ERROR && e.getMessage().getFormattedMessage().contains("发送失败")),
				"写失败必须产生 ERROR 日志（不得静默假成功）");
		assertTrue(appender.events.stream().noneMatch(e ->
						e.getLevel() == Level.DEBUG && e.getMessage().getFormattedMessage().contains("发送结果")),
				"写失败不得输出成功 DEBUG");
	}

	private static class CapturingAppender extends AbstractAppender {
		final CopyOnWriteArrayList<LogEvent> events = new CopyOnWriteArrayList<>();

		CapturingAppender() {
			super("CapturingSendProtoMsgTest", null, null, true, Property.EMPTY_ARRAY);
		}

		@Override
		public void append(LogEvent event) {
			events.add(event.toImmutable());
		}
	}
}
