import 'package:flutter/material.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 打卡习惯（D3 微信级：服务端字段，无客户端种子）
class CheckinHabit {
  const CheckinHabit({
    required this.habitKey,
    required this.habitName,
    this.todayChecked = false,
    this.streakDays = 0,
  });

  /// 习惯标识：sleep / fitness / reading
  final String habitKey;

  /// 习惯名称：早睡 / 健身 / 阅读
  final String habitName;

  /// 今日是否已打卡
  final bool todayChecked;

  /// 已连续坚持天数
  final int streakDays;

  factory CheckinHabit.fromJson(Map<String, dynamic> json) {
    return CheckinHabit(
      habitKey: json['habitKey'] as String? ?? '',
      habitName: json['habitName'] as String? ?? '',
      todayChecked: json['todayChecked'] as bool? ?? false,
      streakDays: json['streakDays'] as int? ?? 0,
    );
  }

  CheckinHabit copyWith({bool? todayChecked, int? streakDays}) {
    return CheckinHabit(
      habitKey: habitKey,
      habitName: habitName,
      todayChecked: todayChecked ?? this.todayChecked,
      streakDays: streakDays ?? this.streakDays,
    );
  }
}

/// 习惯图标映射（纯函数）：早睡月亮 / 健身哑铃 / 阅读书
IconData habitIcon(String habitKey) {
  switch (habitKey) {
    case 'sleep':
      return Icons.nightlight_round;
    case 'fitness':
      return Icons.fitness_center;
    case 'reading':
      return Icons.auto_stories;
    default:
      return Icons.check_circle_outline;
  }
}

/// 习惯专属色映射（纯函数）：早睡 indigo / 健身 warning / 阅读 teal（对齐设计稿）
Color habitColor(String habitKey) {
  switch (habitKey) {
    case 'sleep':
      return OkColors.indigo;
    case 'fitness':
      return OkColors.warning;
    case 'reading':
      return OkColors.teal;
    default:
      return OkColors.blue;
  }
}
