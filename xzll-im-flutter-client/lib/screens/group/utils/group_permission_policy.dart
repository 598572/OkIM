import 'package:get/get.dart';

/// 群权限策略纯函数（feat-group-permissions：单人/全员禁言、转让群主的菜单可见性
/// 与输入框置灰判定）。
///
/// 从 group_members_logic.showMemberActionMenu / chat_logic 的 canSendMessage 抽出，
/// 零 GetX / IO 依赖，全部输入由调用方注入，便于单测钉住权限矩阵。
///
/// 矩阵来源：openspec/changes/feat-group-permissions/specs/group/spec.md
///   - 单人禁言/解禁：群主(除自己/群主) ✓、管理员(仅普通成员) ✓、普通 ✗
///   - 转让群主：群主(点非群主) ✓、其他 ✗
///   - 全员禁言：群主/管理员豁免可发言
class GroupPermissionPolicy {
  GroupPermissionPolicy._();

  /// 是否对某成员显示「禁言/解禁」菜单项。
  ///
  /// 约束：不能操作自己；群主(memberRole=1)不能被禁言。
  /// - 群主：可禁言非自己、非群主成员（即管理员 + 普通成员）
  /// - 管理员：仅可禁言普通成员(memberRole=3)
  /// - 普通成员：无权限
  static bool canMuteMember({
    required bool isOwner,
    required bool isAdmin,
    required int memberRole,
    required bool isSelf,
  }) {
    if (isSelf) return false;
    // 群主不能被禁言
    if (memberRole == 1) return false;
    if (isOwner) return true; // 群主：管理员/普通均可
    if (isAdmin && memberRole == 3) return true; // 管理员：仅普通成员
    return false;
  }

  /// 是否对某成员显示「转让群主」菜单项。
  ///
  /// 仅群主可发起；不能转让给自己。
  /// memberRole=1（群主）即自己，被 isSelf 兜底；显式排除防止语义歧义。
  static bool canTransferOwner({
    required bool isOwner,
    required int memberRole,
    required bool isSelf,
  }) {
    if (!isOwner) return false;
    if (isSelf) return false;
    if (memberRole == 1) return false; // 防御：群主转让给群主无意义
    return true;
  }

  /// 聊天页输入框是否应置灰（禁言维度）。
  ///
  /// 综合判定：
  /// - isMuted：当前用户被单人禁言 → 置灰（群主豁免单人禁言由服务端保证，
  ///   纯函数不预设该不变量，防御性置灰）
  /// - allMuted 且非群主/管理员 → 置灰（全员禁言，管理员/群主豁免）
  ///
  /// 注：群已解散/已退出 等其它置灰原因由调用方（canSendMessage）另行处理，
  /// 本函数只管禁言维度。
  static bool shouldDisableInput({
    required bool isMuted,
    required bool allMuted,
    required bool isOwner,
    required bool isAdmin,
  }) {
    if (isMuted) return true;
    if (allMuted && !isOwner && !isAdmin) return true;
    return false;
  }

  /// 禁言菜单文案：muteFlag=1 → "解除禁言"，否则 → "禁言"。
  static String muteActionLabel({int? muteFlag}) {
    return muteFlag == 1 ? '解除禁言'.tr : '禁言'.tr;
  }

  /// 输入框置灰 / 发送失败时的提示文案（feat-group-permissions）。
  ///
  /// 优先级：单人禁言 > 全员禁言 > 兜底（解散/退出）。
  /// - isMuted → "您已被禁言"
  /// - allMuted 且非群主/管理员 → "全员禁言中"
  /// - 否则 → "您不在该群聊中，无法发送消息"（群解散/已退出场景的兜底）
  ///
  /// 调用方：chat_logic 的 fail 提示 + chat_view 的置灰文案，保证两处语义一致。
  static String disabledInputHint({
    required bool isMuted,
    required bool allMuted,
    required bool isOwner,
    required bool isAdmin,
  }) {
    if (isMuted) return '您已被禁言'.tr;
    if (allMuted && !isOwner && !isAdmin) return '全员禁言中'.tr;
    return '您不在该群聊中，无法发送消息'.tr;
  }

  /// 群发被禁言的服务端业务码（服务端 ProtoResponseCode.MUTED = -5）。
  /// SDK 透传该码到 onMessageStatusChanged 回调第 4 参 / MessageStatusChangedModel.code。
  static const int mutedBizCode = -5;

  /// 群消息发送失败时的提示文案（feat-group-permissions）。
  ///
  /// 优先用服务端业务码（权威），其次按本地禁言态推断（兼容旧链路/解散/退出）：
  /// - [code] == [mutedBizCode](-5) → "您已被禁言"（服务端定论，胜过本地态）
  /// - 其它 code（含 null）→ 走 [disabledInputHint] 按禁言态推断
  ///
  /// 调用方：chat_logic 群发 fail 分支。code 由 SDK 透传，旧链路/非禁言 fail 为 null。
  static String groupSendFailHint({
    int? code,
    required bool isMuted,
    required bool allMuted,
    required bool isOwner,
    required bool isAdmin,
  }) {
    if (code == mutedBizCode) return '您已被禁言'.tr;
    return disabledInputHint(
      isMuted: isMuted,
      allMuted: allMuted,
      isOwner: isOwner,
      isAdmin: isAdmin,
    );
  }
}
