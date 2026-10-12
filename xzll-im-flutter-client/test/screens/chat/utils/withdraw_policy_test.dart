import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/withdraw_policy.dart';

/// WithdrawPolicy 单测（fix-client-ui-quality：从 chat_logic 抽出的纯函数，
/// 接受 myUserId / inFlightGroupWithdrawIds / now 注入，钉住三条撤回规则与 2 分钟边界）。
void main() {
  // 固定 now，排除 DateTime.now() 不确定性。
  final now = DateTime(2026, 8, 7, 12, 0, 0);
  const myUserId = '1001';

  group('canWithdraw', () {
    test('CW1: 非本人消息 → false', () {
      final m = _msg(
        timestamp: now.subtract(const Duration(seconds: 30)),
        fromUserId: '9999', // 别人发的
      );
      expect(
        WithdrawPolicy.canWithdraw(
          message: m,
          myUserId: myUserId,
          inFlightGroupWithdrawIds: const <String>{},
          now: now,
        ),
        isFalse,
      );
    });

    test('CW2: 群撤回在途（inFlight 非空）→ 阻断 false（即便本人且在窗内）', () {
      final m = _msg(timestamp: now.subtract(const Duration(seconds: 30)));
      expect(
        WithdrawPolicy.canWithdraw(
          message: m,
          myUserId: myUserId,
          inFlightGroupWithdrawIds: const <String>{'group-9001'},
          now: now,
        ),
        isFalse,
      );
    });

    test('CW3: 超过 2 分钟 → false', () {
      // 5 分钟，远离边界，明确落在"过期"区
      final m = _msg(timestamp: now.subtract(const Duration(minutes: 5)));
      expect(
        WithdrawPolicy.canWithdraw(
          message: m,
          myUserId: myUserId,
          inFlightGroupWithdrawIds: const <String>{},
          now: now,
        ),
        isFalse,
      );
    });

    test('CW4: 2 分钟内 → true（本人 + 无在途 + 窗内）', () {
      final m = _msg(timestamp: now.subtract(const Duration(seconds: 30)));
      expect(
        WithdrawPolicy.canWithdraw(
          message: m,
          myUserId: myUserId,
          inFlightGroupWithdrawIds: const <String>{},
          now: now,
        ),
        isTrue,
      );
    });

    test('CW5: 边界 119 秒 → true；121 秒 → false', () {
      final m119 = _msg(timestamp: now.subtract(const Duration(seconds: 119)));
      final m121 = _msg(timestamp: now.subtract(const Duration(seconds: 121)));
      expect(
        WithdrawPolicy.canWithdraw(
          message: m119,
          myUserId: myUserId,
          inFlightGroupWithdrawIds: const <String>{},
          now: now,
        ),
        isTrue,
        reason: '119s → inMinutes=1 < 2 → 可撤回',
      );
      expect(
        WithdrawPolicy.canWithdraw(
          message: m121,
          myUserId: myUserId,
          inFlightGroupWithdrawIds: const <String>{},
          now: now,
        ),
        isFalse,
        reason: '121s → inMinutes=2，不满足 < 2 → 不可撤回',
      );
    });

    // ===== feat-group-permissions：群主/管理员撤回他人（对齐权限矩阵）=====

    test('CW6: 群聊·群主可撤回他人消息（窗内）→ true', () {
      final m = _msg(
        timestamp: now.subtract(const Duration(seconds: 30)),
        fromUserId: '9999', // 他人消息
      );
      expect(
        WithdrawPolicy.canWithdraw(
          message: m,
          myUserId: myUserId,
          inFlightGroupWithdrawIds: const <String>{},
          isGroupChat: true,
          isGroupOwner: true,
          now: now,
        ),
        isTrue,
      );
    });

    test('CW7: 群聊·管理员可撤回他人消息（窗内）→ true', () {
      final m = _msg(
        timestamp: now.subtract(const Duration(seconds: 30)),
        fromUserId: '9999',
      );
      expect(
        WithdrawPolicy.canWithdraw(
          message: m,
          myUserId: myUserId,
          inFlightGroupWithdrawIds: const <String>{},
          isGroupChat: true,
          isGroupAdmin: true,
          now: now,
        ),
        isTrue,
      );
    });

    test('CW8: 群聊·普通成员不可撤回他人消息 → false', () {
      final m = _msg(
        timestamp: now.subtract(const Duration(seconds: 30)),
        fromUserId: '9999',
      );
      expect(
        WithdrawPolicy.canWithdraw(
          message: m,
          myUserId: myUserId,
          inFlightGroupWithdrawIds: const <String>{},
          isGroupChat: true,
          now: now,
        ),
        isFalse,
      );
    });

    test('CW9: 群聊·群主撤回他人但超过 2 分钟 → false', () {
      final m = _msg(
        timestamp: now.subtract(const Duration(minutes: 5)),
        fromUserId: '9999',
      );
      expect(
        WithdrawPolicy.canWithdraw(
          message: m,
          myUserId: myUserId,
          inFlightGroupWithdrawIds: const <String>{},
          isGroupChat: true,
          isGroupOwner: true,
          now: now,
        ),
        isFalse,
      );
    });

    test('CW10: 群聊·群主撤回自己消息（窗内）→ true（回归保护）', () {
      final m = _msg(timestamp: now.subtract(const Duration(seconds: 30)));
      expect(
        WithdrawPolicy.canWithdraw(
          message: m,
          myUserId: myUserId,
          inFlightGroupWithdrawIds: const <String>{},
          isGroupChat: true,
          isGroupOwner: true,
          now: now,
        ),
        isTrue,
      );
    });

    test('CW11: 非群聊(isGroupChat=false)·即便误传 owner 也不可撤回他人 → false', () {
      final m = _msg(
        timestamp: now.subtract(const Duration(seconds: 30)),
        fromUserId: '9999',
      );
      expect(
        WithdrawPolicy.canWithdraw(
          message: m,
          myUserId: myUserId,
          inFlightGroupWithdrawIds: const <String>{},
          isGroupChat: false,
          isGroupOwner: true, // 单聊无视角色
          now: now,
        ),
        isFalse,
      );
    });
  });
}

/// 本地最小构造工厂：只填 withdraw 判定关心的字段（timestamp / fromUserId）。
ChatMessage _msg({
  required DateTime timestamp,
  String fromUserId = '1001',
}) {
  return ChatMessage(
    clientMsgId: 'c1',
    msgId: 's1',
    content: 'hi',
    fromUserId: fromUserId,
    toUserId: '1002',
    type: 1,
    status: MessageStatus.serverReceived,
    timestamp: timestamp,
    chatId: '100-1-1001-1002',
  );
}
