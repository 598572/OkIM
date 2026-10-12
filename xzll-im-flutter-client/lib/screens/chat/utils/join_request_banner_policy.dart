/// 群聊页顶部「加入申请」横条显示策略（纯函数，供单测）。
///
/// 群广场审核制：仅群主/管理员可见；有待审才显示；本次会话内关闭后不再出现。
class JoinRequestBannerPolicy {
  JoinRequestBannerPolicy._();

  static bool shouldShow({
    required int pendingCount,
    required bool isOwner,
    required bool isAdmin,
    required bool dismissed,
  }) {
    if (dismissed) return false;
    if (pendingCount <= 0) return false;
    return isOwner || isAdmin;
  }
}
