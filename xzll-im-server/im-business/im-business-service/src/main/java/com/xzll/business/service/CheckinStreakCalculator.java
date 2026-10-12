package com.xzll.business.service;

import lombok.Data;

import java.time.LocalDate;
import java.util.Collection;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/**
 * @Author: hzz
 * @Date: 2026-08-20
 * @Description: 打卡连续天数纯函数计算器（ch7 一起打卡，无 IO 依赖可单测）
 */
public final class CheckinStreakCalculator {

    private CheckinStreakCalculator() {
    }

    /**
     * 习惯种子注册表：默认早睡/健身/阅读（对齐设计稿）
     */
    public static final List<HabitDef> HABIT_SEEDS = List.of(
            new HabitDef("sleep", "早睡"),
            new HabitDef("fitness", "健身"),
            new HabitDef("reading", "阅读")
    );

    /**
     * 习惯定义
     */
    @Data
    public static class HabitDef {
        private final String habitKey;
        private final String habitName;

        public HabitDef(String habitKey, String habitName) {
            this.habitKey = habitKey;
            this.habitName = habitName;
        }
    }

    /**
     * 判断习惯 key 是否在种子注册表内
     */
    public static boolean isValidHabitKey(String habitKey) {
        if (habitKey == null) {
            return false;
        }
        return HABIT_SEEDS.stream().anyMatch(h -> h.getHabitKey().equals(habitKey));
    }

    /**
     * 今日是否已打卡
     */
    public static boolean isCheckedToday(Collection<LocalDate> dates, LocalDate today) {
        return dates != null && dates.contains(today);
    }

    /**
     * 连续天数：从今天（已打卡）或昨天（今天未打卡）往回数连续天数，断档即止。
     *
     * @param dates 该习惯全部打卡日期（去重与否均可）
     * @param today 当前日期（注入便于测试）
     */
    public static int computeStreakDays(Collection<LocalDate> dates, LocalDate today) {
        if (dates == null || dates.isEmpty()) {
            return 0;
        }
        Set<LocalDate> set = new HashSet<>(dates);
        LocalDate cursor = set.contains(today) ? today : today.minusDays(1);
        int days = 0;
        while (set.contains(cursor)) {
            days++;
            cursor = cursor.minusDays(1);
        }
        return days;
    }
}
