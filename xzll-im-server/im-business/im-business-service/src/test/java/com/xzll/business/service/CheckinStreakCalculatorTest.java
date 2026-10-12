package com.xzll.business.service;

import org.junit.jupiter.api.Test;

import java.time.LocalDate;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * CheckinStreakCalculator 纯函数单测（D3 一起打卡）
 *
 * 覆盖：今日已打卡判断 / 连续天数计算（含今天/截至昨天/断档/单日/空） / 习惯种子注册表
 */
class CheckinStreakCalculatorTest {

    private final LocalDate today = LocalDate.of(2026, 8, 20);

    @Test
    void computeStreak_todayChecked_chainIncludesToday() {
        // 18/19/20 连续三天 → 3
        List<LocalDate> dates = List.of(
                LocalDate.of(2026, 8, 18),
                LocalDate.of(2026, 8, 19),
                LocalDate.of(2026, 8, 20));
        assertEquals(3, CheckinStreakCalculator.computeStreakDays(dates, today));
    }

    @Test
    void computeStreak_todayNotChecked_chainEndsYesterday() {
        // 今天未打卡，17/18/19 连续 → 3
        List<LocalDate> dates = List.of(
                LocalDate.of(2026, 8, 17),
                LocalDate.of(2026, 8, 18),
                LocalDate.of(2026, 8, 19));
        assertEquals(3, CheckinStreakCalculator.computeStreakDays(dates, today));
    }

    @Test
    void computeStreak_gapBreaksStreak() {
        // 16 与 18/19 之间有断档 → 只算 18/19 → 2
        List<LocalDate> dates = List.of(
                LocalDate.of(2026, 8, 16),
                LocalDate.of(2026, 8, 18),
                LocalDate.of(2026, 8, 19));
        assertEquals(2, CheckinStreakCalculator.computeStreakDays(dates, today));
    }

    @Test
    void computeStreak_onlyToday_returnsOne() {
        assertEquals(1, CheckinStreakCalculator.computeStreakDays(List.of(today), today));
    }

    @Test
    void computeStreak_todayChecked_yesterdayMissing_returnsOne() {
        // 昨天没打、今天打了 → 连续 1 天
        assertEquals(1, CheckinStreakCalculator.computeStreakDays(
                List.of(today, LocalDate.of(2026, 8, 10)), today));
    }

    @Test
    void computeStreak_empty_returnsZero() {
        assertEquals(0, CheckinStreakCalculator.computeStreakDays(List.of(), today));
    }

    @Test
    void isCheckedToday_trueWhenTodayInDates() {
        assertTrue(CheckinStreakCalculator.isCheckedToday(List.of(today), today));
        assertFalse(CheckinStreakCalculator.isCheckedToday(
                List.of(LocalDate.of(2026, 8, 19)), today));
        assertFalse(CheckinStreakCalculator.isCheckedToday(List.of(), today));
    }

    @Test
    void habitSeeds_threeDefaults() {
        // 默认习惯种子：早睡/健身/阅读
        assertEquals(3, CheckinStreakCalculator.HABIT_SEEDS.size());
        assertEquals("sleep", CheckinStreakCalculator.HABIT_SEEDS.get(0).getHabitKey());
        assertEquals("早睡", CheckinStreakCalculator.HABIT_SEEDS.get(0).getHabitName());
        assertEquals("fitness", CheckinStreakCalculator.HABIT_SEEDS.get(1).getHabitKey());
        assertEquals("reading", CheckinStreakCalculator.HABIT_SEEDS.get(2).getHabitKey());
    }

    @Test
    void isValidHabitKey_rejectsUnknown() {
        assertTrue(CheckinStreakCalculator.isValidHabitKey("sleep"));
        assertFalse(CheckinStreakCalculator.isValidHabitKey("unknown"));
        assertFalse(CheckinStreakCalculator.isValidHabitKey(null));
    }
}
