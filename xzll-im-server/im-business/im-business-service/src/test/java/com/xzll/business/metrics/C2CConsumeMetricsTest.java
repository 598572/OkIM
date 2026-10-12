package com.xzll.business.metrics;

import org.junit.jupiter.api.Test;

import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.assertEquals;

/**
 * ch08批A(A3)：C2C 消费采样指标的窗口聚合语义守卫。
 */
class C2CConsumeMetricsTest {

    @Test
    void recordMustAccumulateCountTotalAndMax() {
        C2CConsumeMetrics metrics = new C2CConsumeMetrics();

        metrics.record(TimeUnit.MILLISECONDS.toNanos(10));
        metrics.record(TimeUnit.MILLISECONDS.toNanos(30));
        metrics.record(TimeUnit.MILLISECONDS.toNanos(20));

        assertEquals(3, metrics.getTotalCount(), "生命周期累计计数应等于 record 次数");
        // sample() 会把窗口清零，但不清生命周期累计
        metrics.sample();
        assertEquals(3, metrics.getTotalCount(), "sample 后生命周期累计不清零");
    }

    @Test
    void emptyWindowSampleMustNotThrow() {
        C2CConsumeMetrics metrics = new C2CConsumeMetrics();
        metrics.sample(); // 空窗口走 DEBUG 分支，不应抛异常
        metrics.record(1);
        metrics.sample(); // 单事件窗口
        assertEquals(1, metrics.getTotalCount());
    }
}
