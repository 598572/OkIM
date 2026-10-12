import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/sender_display_name.dart';

/// CH7W-009：push 会话摘要发送者名纯函数。
/// 自己 → 「我」；有服务端昵称（fromNickname）→ 昵称；无 → null（绝不展示裸 ID 前 8 位）。
void main() {
  group('pushSenderName', () {
    test('自己发送显示「我」', () {
      expect(
        pushSenderName(
          fromUserId: '1001',
          currentUserId: '1001',
          fromNickname: '林哥',
        ),
        '我',
      );
    });

    test('有昵称缓存用昵称', () {
      expect(
        pushSenderName(
          fromUserId: '9002',
          currentUserId: '1001',
          fromNickname: '林哥',
        ),
        '林哥',
      );
    });

    test('无昵称返回 null（不泄漏裸 ID）', () {
      expect(
        pushSenderName(
          fromUserId: '9002',
          currentUserId: '1001',
        ),
        isNull,
      );
    });
  });
}
