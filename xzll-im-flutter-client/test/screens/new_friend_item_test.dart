import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/friend_request.dart';
import 'package:xzll_im_flutter_client/screens/friend_request_screen.dart';

/// 新的朋友行（照稿 s-newfriends .nf-item）widget test：状态按钮组四态。
FriendRequest _r(int status) => FriendRequest(
      requestId: 'r$status',
      fromUserId: 'u1',
      fromUserName: '白小满',
      toUserId: 'me',
      requestMessage: '通过二维码搜索添加',
      status: status,
      createTime: DateTime(2026, 8, 1),
    );

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('待处理：忽略 outline + 接受 primary，点击回调触发', (tester) async {
    var accepted = 0;
    var ignored = 0;
    await tester.pumpWidget(_wrap(NewFriendItem.received(
      request: _r(0),
      onAccept: () => accepted++,
      onIgnore: () => ignored++,
    )));

    expect(tester.takeException(), isNull);
    expect(find.text('白小满'), findsOneWidget);
    expect(find.text('通过二维码搜索添加'), findsOneWidget);
    expect(find.text('接受'), findsOneWidget);
    expect(find.text('忽略'), findsOneWidget);

    await tester.tap(find.text('接受'));
    await tester.tap(find.text('忽略'));
    expect(accepted, 1);
    expect(ignored, 1);
  });

  testWidgets('已同意：灰 disabled「已添加」', (tester) async {
    await tester.pumpWidget(_wrap(NewFriendItem.received(request: _r(1))));
    expect(find.text('已添加'), findsOneWidget);
    expect(find.text('接受'), findsNothing);
  });

  testWidgets('已拒绝：灰「已忽略」；已过期：灰「等待验证」', (tester) async {
    await tester.pumpWidget(
        _wrap(ListView(children: [NewFriendItem.received(request: _r(2))])));
    expect(find.text('已忽略'), findsOneWidget);

    await tester.pumpWidget(
        _wrap(ListView(children: [NewFriendItem.received(request: _r(3))])));
    expect(find.text('等待验证'), findsOneWidget);
  });

  testWidgets('发出的申请：右端灰字状态，无操作按钮', (tester) async {
    await tester.pumpWidget(_wrap(ListView(children: [
          NewFriendItem.sent(request: _r(0)),
        ])));
    expect(tester.takeException(), isNull);
    expect(find.text('等待对方验证'), findsOneWidget);
    expect(find.text('接受'), findsNothing);
    expect(find.text('忽略'), findsNothing);
  });
}
