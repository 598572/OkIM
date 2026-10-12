import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/chat_display_name.dart';

/// PP-149：聊天页空态标题不应显示裸 ID。
///
/// 现象：清空聊天记录后，空态中央显示 `146539089920`（targetUserId 原值），
/// 而 AppBar 正常显示昵称。根因是空态只读 `conversation.name`，
/// 而该字段在部分入口被塞入 targetUserId 兜底值。
void main() {
  group('chatEmptyDisplayName（空态展示名解析）', () {
    test('优先取已加载的用户昵称', () {
      final n = chatEmptyDisplayName(
        userFullName: 'xzll测试账号003',
        userName: '18211068788',
        targetUserName: null,
        name: '146539089920',
        targetUserId: '146539089920',
      );
      expect(n, 'xzll测试账号003');
    });

    test('userFullName 为空时取 userName', () {
      final n = chatEmptyDisplayName(
        userFullName: null,
        userName: '18211068788',
        targetUserName: null,
        name: '',
        targetUserId: '146539089920',
      );
      expect(n, '18211068788');
    });

    test('再次回退到会话自带的 targetUserName', () {
      final n = chatEmptyDisplayName(
        userFullName: null,
        userName: null,
        targetUserName: '账号003',
        name: '',
        targetUserId: null,
      );
      expect(n, '账号003');
    });

    test('name 恰为裸 targetUserId 时不用它，给「未知用户」', () {
      final n = chatEmptyDisplayName(
        userFullName: null,
        userName: null,
        targetUserName: null,
        name: '146539089920',
        targetUserId: '146539089920',
      );
      expect(n, '未知用户');
    });

    test('name 是正常名字（非裸 ID）时仍可用', () {
      final n = chatEmptyDisplayName(
        userFullName: null,
        userName: null,
        targetUserName: null,
        name: '账号003',
        targetUserId: '146539089920',
      );
      expect(n, '账号003');
    });

    test('全部为空给「未知用户」', () {
      final n = chatEmptyDisplayName(
        userFullName: null,
        userName: null,
        targetUserName: null,
        name: '',
        targetUserId: null,
      );
      expect(n, '未知用户');
    });
  });
}
