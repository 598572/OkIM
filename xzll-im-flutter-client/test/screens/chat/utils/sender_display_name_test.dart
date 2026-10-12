import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/sender_display_name.dart';

void main() {
  const currentUserId = '1001';

  test('自己 → 我', () {
    expect(
      senderDisplayName(
        userId: currentUserId,
        currentUserId: currentUserId,
        isGroupChat: true,
        targetUserName: null,
        groupMemberNames: const {},
      ),
      '我',
    );
  });

  test('单聊缺省昵称 → 未知用户', () {
    expect(
      senderDisplayName(
        userId: '2002',
        currentUserId: currentUserId,
        isGroupChat: false,
        targetUserName: null,
        groupMemberNames: const {},
      ),
      '未知用户',
    );
  });

  test('单聊展示目标昵称', () {
    expect(
      senderDisplayName(
        userId: '2002',
        currentUserId: currentUserId,
        isGroupChat: false,
        targetUserName: '张三',
        groupMemberNames: const {},
      ),
      '张三',
    );
  });

  test('群聊命中昵称映射', () {
    expect(
      senderDisplayName(
        userId: '2002',
        currentUserId: currentUserId,
        isGroupChat: true,
        targetUserName: null,
        groupMemberNames: const {'2002': '李四'},
      ),
      '李四',
    );
  });

  test('群聊未命中且长 ID → 截断前 8 位（不越界）', () {
    expect(
      senderDisplayName(
        userId: '2087012116957847558',
        currentUserId: currentUserId,
        isGroupChat: true,
        targetUserName: null,
        groupMemberNames: const {},
      ),
      '20870121',
    );
  });

  test('群聊未命中且短 ID（<8 位）→ 原样返回，不抛 RangeError（红屏回归）', () {
    expect(
      () => senderDisplayName(
        userId: '1',
        currentUserId: currentUserId,
        isGroupChat: true,
        targetUserName: null,
        groupMemberNames: const {},
      ),
      returnsNormally,
    );
    expect(
      senderDisplayName(
        userId: '1',
        currentUserId: currentUserId,
        isGroupChat: true,
        targetUserName: null,
        groupMemberNames: const {},
      ),
      '1',
    );
  });

  test('群聊空 userId → 未知用户', () {
    expect(
      senderDisplayName(
        userId: '',
        currentUserId: currentUserId,
        isGroupChat: true,
        targetUserName: null,
        groupMemberNames: const {},
      ),
      '未知用户',
    );
  });
}
