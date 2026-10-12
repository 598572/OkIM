import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/chat/message_read_detail_page.dart';

/// 群已读详情页段头分母：服务端已把发送者从 readUsers/unreadUsers 两表排除，
/// 故 total 应取 readCount+unreadCount，而非含发送者的 memberCount。
void main() {
  testWidgets('详情页已读段头分母排除发送者', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MessageReadDetailPage(
          msgId: 's-1',
          detail: {
            'readCount': 2,
            'unreadCount': 0,
            'memberCount': 3, // 服务端含发送者的全量成员数
            'readUsers': [
              {'userId': 'u2', 'nickname': 'B'},
              {'userId': 'u3', 'nickname': 'C'},
            ],
            'unreadUsers': [],
          },
        ),
      ),
    );
    // 修复前：memberCount=3 作分母 → '已读 (2/3)' (RED)
    // 修复后：total=readCount+unreadCount=2 → '已读 (2/2)' (GREEN)
    expect(find.text('已读 (2/2)'), findsOneWidget);
    expect(find.text('已读 (2/3)'), findsNothing);
  });

  testWidgets('有未读成员时 total 仍为 readCount+unreadCount', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MessageReadDetailPage(
          msgId: 's-2',
          detail: {
            'readCount': 1,
            'unreadCount': 1,
            'memberCount': 3,
            'readUsers': [
              {'userId': 'u2', 'nickname': 'B'},
            ],
            'unreadUsers': [
              {'userId': 'u3', 'nickname': 'C'},
            ],
          },
        ),
      ),
    );
    expect(find.text('已读 (1/2)'), findsOneWidget);
  });
}
