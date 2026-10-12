import 'package:get/get.dart';

/// 群通话人数上限纯函数（feat-call-group）。
///
/// 与服务端 VideoCallServiceImpl D8 校验对齐：上限含发起人，视频≤9、语音≤16。
/// 零 GetX / IO 依赖，输入由调用方注入，便于单测钉住边界。
class GroupCallPolicy {
  GroupCallPolicy._();

  /// 视频通话人数上限（含发起人）
  static const int videoMaxMembers = 9;

  /// 语音通话人数上限（含发起人）
  static const int voiceMaxMembers = 16;

  /// 群通话时长提醒阈值（秒）：55 分钟（6.2.1）。
  /// LiveKit token 有效期 1 小时，55 分钟提醒留 5 分钟缓冲；只提示不强制挂断。
  static const int warnDurationSeconds = 55 * 60;

  /// 通话计时是否到达群通话提醒阈值（>= 判定防跳秒漏判，重复提示由调用方 once 标志防）。
  static bool shouldWarnDuration(int seconds) => seconds >= warnDurationSeconds;

  /// 按媒体类型取人数上限：2=语音按 16，其余（1=视频）按 9
  static int maxMembersFor(int mediaType) =>
      mediaType == 2 ? voiceMaxMembers : videoMaxMembers;

  /// 校验被邀请人数（不含发起人）。
  /// 返回 null 表示通过；返回错误文案表示拦截（调用方 snack 提示）。
  static String? validateInviteeCount({
    required int inviteeCount,
    required int mediaType,
  }) {
    if (inviteeCount <= 0) {
      return '请至少选择一位群成员'.tr;
    }
    final max = maxMembersFor(mediaType);
    if (inviteeCount + 1 > max) {
      final type = mediaType == 2 ? '语音'.tr : '视频'.tr;
      return '$type${'通话最多支持 @max 人（含自己），请减少参与成员'.trParams({'max': '$max'})}';
    }
    return null;
  }
}
