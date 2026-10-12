import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/widgets/group/group_avatar.dart';

/// 走查反馈：单聊/群聊区分不明显——群头像右上角「群」标识小徽标
/// （成员数角标方案已按作者意见废弃，换更直观的标识徽标）。
void main() {
  testWidgets('showGroupMark=true → 右上角渲染「群」标识', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: GroupAvatar(
              memberAvatarUrls: ['http://a/1.png'],
              size: 48,
              showGroupMark: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('群'), findsOneWidget, reason: '右上角群标识必须可见');
  });

  testWidgets('showGroupMark=false → 不渲染标识', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: GroupAvatar(memberAvatarUrls: const []),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('群'), findsNothing);
  });
}
