import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';

/// 消息撤回窗口判定（纯函数，零 GetX 依赖）。
///
/// fix-client-ui-quality：从 chat_logic 的 canWithdrawMessage 抽出。关键改动：
/// 接受 myUserId / inFlightGroupWithdrawIds / now 作参数（不读 _appData / Rx /
/// DateTime.now()），测试可注入，钉住"非本人/在途阻断/2 分钟窗口"边界。
class WithdrawPolicy {
  WithdrawPolicy._();

  /// 是否可撤回：
  /// 1. 本人消息，或群聊中当前用户为群主/管理员（可撤回他人消息，对齐权限矩阵）；
  /// 2. 当前无群撤回在途（群撤回状态机单飞阻断，保证 SDK pending 单字段不被
  ///    并发覆盖）；
  /// 3. 发送时间在 2 分钟窗口内。
  ///
  /// [isGroupChat]/[isGroupOwner]/[isGroupAdmin] 仅群聊撤回他人时需要；
  /// 单聊与普通成员缺省（false）→ 仅能撤回本人消息，行为与历史一致。
  static bool canWithdraw({
    required ChatMessage message,
    required String myUserId,
    required Set<String> inFlightGroupWithdrawIds,
    bool isGroupChat = false,
    bool isGroupOwner = false,
    bool isGroupAdmin = false,
    DateTime? now,
  }) {
    final isMine = message.fromUserId == myUserId;
    // 群聊中群主/管理员可撤回他人消息（feat-group-permissions 权限矩阵）；
    // 单聊与普通成员仅能撤回本人消息。
    final canWithdrawOthers = isGroupChat && (isGroupOwner || isGroupAdmin);
    if (!isMine && !canWithdrawOthers) return false;
    if (inFlightGroupWithdrawIds.isNotEmpty) return false;
    final diff = (now ?? DateTime.now()).difference(message.timestamp);
    return diff.inMinutes < 2;
  }
}
