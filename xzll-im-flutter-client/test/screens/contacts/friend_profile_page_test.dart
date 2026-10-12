import 'package:dio/dio.dart' as dio;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/friend.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/screens/contacts/contacts_logic.dart';
import 'package:xzll_im_flutter_client/screens/contacts/friend_profile_page.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 好友资料页（照稿 s-profile）widget test：大头像 + 性别图标 +
/// 双操作按钮 + cell 组；拉黑态发消息禁用。
Friend _f({int sex = 1, bool blocked = false, String? remark}) => Friend(
  friendId: 'u100',
  friendName: '林小风',
  friendSex: sex,
  blackFlag: blocked,
  remark: remark,
);

void main() {
  testWidgets('男好友：头像/名字/性别图标/双按钮/cell 组渲染，无红屏', (tester) async {
    await tester.pumpWidget(MaterialApp(home: FriendProfilePage(friend: _f())));

    expect(tester.takeException(), isNull);
    expect(find.text('林小风'), findsOneWidget);
    expect(find.byIcon(Icons.male), findsOneWidget);
    expect(find.text('发消息'), findsOneWidget);
    expect(find.text('音视频通话'), findsOneWidget);
    expect(find.text('备注和标签'), findsOneWidget);
    expect(find.text('设置备注'), findsOneWidget);
    expect(find.text('性别'), findsOneWidget);
    expect(find.text('男'), findsOneWidget);
  });

  testWidgets('女好友：性别图标为 female + 值为女', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: FriendProfilePage(friend: _f(sex: 0))),
    );

    expect(find.byIcon(Icons.female), findsOneWidget);
    expect(find.byIcon(Icons.male), findsNothing);
    expect(find.text('女'), findsOneWidget);
  });

  testWidgets('拉黑好友：发消息按钮显示禁用文案', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: FriendProfilePage(friend: _f(blocked: true))),
    );

    expect(find.text('已拉黑，无法发消息'), findsOneWidget);
    expect(find.text('发消息'), findsNothing);
  });

  testWidgets('已设置备注：展示名走备注，备注 cell 展示备注值', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: FriendProfilePage(friend: _f(remark: '风哥')),
      ),
    );

    expect(find.text('备注和标签'), findsOneWidget);
    // 备注优先作为展示名：头部名字 + 备注值各一处
    expect(find.text('风哥'), findsWidgets);
  });

  // ==================== CH7W-044：删除好友入口 ====================

  testWidgets('删除好友 cell 存在且为 danger 红字', (tester) async {
    await tester.pumpWidget(MaterialApp(home: FriendProfilePage(friend: _f())));

    final text = tester.widget<Text>(find.text('删除好友'));
    expect(text.style?.color, OkColors.danger, reason: '删除好友必须为 danger 红字');
  });

  testWidgets('点删除好友 → danger 确认弹窗；确认后调删除接口并返回上一页', (tester) async {
    // 服务端响应拦截：HTTP 200 + code==1 模拟删除成功
    final responder = dio.InterceptorsWrapper(
      onRequest: (options, handler) => handler.resolve(
        dio.Response(
          requestOptions: options,
          statusCode: 200,
          data: {'code': 1, 'msg': 'ok', 'data': true},
        ),
      ),
    );
    DioClient.dio.interceptors.insert(0, responder);
    addTearDown(() => DioClient.dio.interceptors.remove(responder));

    Get.testMode = true;
    Get.put(AppData()..user.value = User(id: '1001', userName: 'me'));
    Get.put(ContactsLogic());
    addTearDown(Get.reset);

    // 从宿主页 push 资料页：删除成功后 Get.back 应回到宿主页
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: TextButton(
                onPressed: () => Navigator.push(
                  ctx,
                  MaterialPageRoute(
                    builder: (_) => FriendProfilePage(friend: _f()),
                  ),
                ),
                child: const Text('打开资料'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开资料'));
    await tester.pumpAndSettle();

    expect(find.text('删除好友'), findsOneWidget);

    // danger 确认弹窗（OkAlert.danger：标题 + 红底「删除」按钮）
    await tester.tap(find.text('删除好友'));
    await tester.pumpAndSettle();
    expect(find.text('删除后，你将不再和「林小风」是好友关系'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);

    // 确认 → 调 FriendService.deleteFriend（拦截器命中）→ 页面返回
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('打开资料'), findsOneWidget, reason: '删除成功后应返回上一页');
    expect(find.text('删除好友'), findsNothing);

    // 冲刷删除成功 toast（2s 自动关闭 Timer），避免 pending timer
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('点删除好友 → 取消：不调接口不跳转', (tester) async {
    var hitCount = 0;
    final capture = dio.InterceptorsWrapper(
      onRequest: (options, handler) {
        if (options.uri.path.endsWith('/friend/delete')) hitCount++;
        handler.reject(
          dio.DioException(
            requestOptions: options,
            type: dio.DioExceptionType.cancel,
          ),
        );
      },
    );
    DioClient.dio.interceptors.insert(0, capture);
    addTearDown(() => DioClient.dio.interceptors.remove(capture));

    Get.testMode = true;
    Get.put(AppData()..user.value = User(id: '1001', userName: 'me'));
    Get.put(ContactsLogic());
    addTearDown(Get.reset);

    await tester.pumpWidget(
      GetMaterialApp(home: FriendProfilePage(friend: _f())),
    );
    await tester.tap(find.text('删除好友'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(hitCount, 0, reason: '取消确认不得调用删除接口');
    expect(find.text('删除好友'), findsOneWidget, reason: '取消后停留在资料页');
    expect(tester.takeException(), isNull);
  });
}
