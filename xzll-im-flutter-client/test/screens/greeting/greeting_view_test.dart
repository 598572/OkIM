import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/models/request/friend_request_send_request.dart';
import 'package:xzll_im_flutter_client/models/social/greeting.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/greeting/greeting_controller.dart';
import 'package:xzll_im_flutter_client/screens/greeting/greeting_view.dart';

/// 打招呼页（分片 2 照稿）：空态升级完整空态 + 卡片样式换令牌。
/// 走查 6 轮产品闭环（作者拍板 A 方案）：接受招呼 → 自动发起好友申请。
void main() {
  late GreetingController c;

  setUp(Get.reset);
  tearDown(Get.reset);

  Future<void> pumpGreeting(WidgetTester tester) async {
    // PP-013 补钉后：列表加载改为可注入。此前测试环境 HTTP 恒 400，
    // 旧断言依赖「异步未完成时 loadFailed 尚为 false」的侥幸时序来渲染空态，
    // 且把「失败渲染成空态」这一缺陷行为钉成了预期。
    // 改为注入「成功+空列表」，空态/列表各用例语义稳定、不再依赖真实网络时序。
    c = GreetingController(
      loadGreetingsImpl: ({int? page}) async =>
          ApiResponse.success(const {'records': <Map<String, dynamic>>[], 'total': 0}),
    );
    Get.put(c);
    await tester.pumpWidget(
      GetMaterialApp(
        getPages: [
          GetPage(
            name: RouterName.nearbyUsers,
            page: () => const Scaffold(body: Text('nearby')),
          ),
        ],
        home: const GreetingView(),
      ),
    );
    // onInit 的 loadGreetings 异步完成：测试环境 HTTP 被 mock 为 400 → 空列表
    await tester.pumpAndSettle();
  }

  testWidgets('无招呼 → 完整空态（标题+副文案+去附近看看按钮），无红屏', (tester) async {
    await pumpGreeting(tester);

    expect(find.text('还没有收到招呼'), findsOneWidget);
    expect(find.text('去附近的人逛一圈，给新朋友打个招呼吧'), findsOneWidget);
    expect(find.text('去附近看看'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('有招呼 → 昵称/内容/接受与拒绝操作', (tester) async {
    await pumpGreeting(tester);

    c.greetings.add(
      Greeting(
        id: 'g1',
        fromUserId: 'u1',
        toUserId: 'me',
        content: '你好，很高兴认识你！',
        nickname: '阿哲',
      ),
    );
    await tester.pump();

    expect(find.text('阿哲'), findsOneWidget);
    expect(find.text('你好，很高兴认识你！'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(find.byIcon(Icons.close), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('接受招呼 → 自动发起好友申请（from=我/to=打招呼方/内容=招呼语）', (tester) async {
    final appData = AppData();
    appData.user.value = User(id: 'me', userName: 'me');
    Get.put(appData);

    FriendRequestSendRequest? sent;
    c = GreetingController(
      handleGreetingImpl: (_) async => ApiResponse.success(true),
      sendFriendRequestImpl: (r) async {
        sent = r;
        return ApiResponse.success('rid1');
      },
    );
    Get.put(c);
    c.greetings.add(
      Greeting(
        id: 'g1',
        fromUserId: 'u1',
        toUserId: 'me',
        content: '你好，很高兴认识你！',
        nickname: '阿哲',
      ),
    );
    await tester.pumpWidget(
      GetMaterialApp(
        getPages: [
          GetPage(
            name: RouterName.nearbyUsers,
            page: () => const Scaffold(body: Text('nearby')),
          ),
        ],
        home: const GreetingView(),
      ),
    );
    await tester.pumpAndSettle();

    await c.handleGreeting(c.greetings.first, 'accept');
    await tester.pumpAndSettle();

    expect(sent, isNotNull);
    expect(sent!.fromUserId, 'me');
    expect(sent!.toUserId, 'u1');
    expect(sent!.requestMessage, '你好，很高兴认识你！');
    expect(find.text('已接受，好友申请已发送'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 消化 snackbar：触发自动关闭 Timer → 跑完关闭动画 → 销毁 overlay
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('走查#5回归：点击对勾 IconButton 本身触发接受（onPressed 必须真调用）', (tester) async {
    final appData = AppData();
    appData.user.value = User(id: 'me', userName: 'me');
    Get.put(appData);

    var sendCount = 0;
    c = GreetingController(
      handleGreetingImpl: (_) async => ApiResponse.success(true),
      sendFriendRequestImpl: (r) async {
        sendCount++;
        return ApiResponse.success('rid1');
      },
    );
    Get.put(c);
    c.greetings.add(
      Greeting(
        id: 'g1',
        fromUserId: 'u1',
        toUserId: 'me',
        content: '你好，很高兴认识你！',
        nickname: '阿哲',
      ),
    );
    await tester.pumpWidget(GetMaterialApp(home: const GreetingView()));
    await tester.pumpAndSettle();

    // 关键差异：走 tester.tap 点真实 IconButton。旧用例全部直调
    // controller.handleGreeting，抓不住 297acaeb「onPressed 返回闭包但从不
    // 调用」的回归——真机上对勾/红叉点击无反应。
    await tester.tap(find.byIcon(Icons.check));
    await tester.pumpAndSettle();

    expect(sendCount, 1);
    expect(find.text('已接受，好友申请已发送'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('走查#5回归：点击红叉 IconButton 本身触发拒绝且不发好友申请', (tester) async {
    final appData = AppData();
    appData.user.value = User(id: 'me', userName: 'me');
    Get.put(appData);

    var sendCount = 0;
    c = GreetingController(
      handleGreetingImpl: (_) async => ApiResponse.success(true),
      sendFriendRequestImpl: (r) async {
        sendCount++;
        return ApiResponse.success('rid1');
      },
    );
    Get.put(c);
    c.greetings.add(
      Greeting(id: 'g1', fromUserId: 'u1', toUserId: 'me', content: '你好'),
    );
    await tester.pumpWidget(GetMaterialApp(home: const GreetingView()));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    expect(sendCount, 0);
    expect(find.text('已拒绝'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('已是好友（服务端拒）→ 提示「对方已是你的好友」而非静默', (tester) async {
    final appData = AppData();
    appData.user.value = User(id: 'me', userName: 'me');
    Get.put(appData);

    c = GreetingController(
      handleGreetingImpl: (_) async => ApiResponse.success(true),
      sendFriendRequestImpl: (_) async =>
          ApiResponse.error('你们已经是好友了'),
    );
    Get.put(c);
    c.greetings.add(
      Greeting(id: 'g1', fromUserId: 'u1', toUserId: 'me', content: '你好'),
    );
    await tester.pumpWidget(GetMaterialApp(home: const GreetingView()));
    await tester.pumpAndSettle();

    await c.handleGreeting(c.greetings.first, 'accept');
    await tester.pumpAndSettle();

    expect(find.text('对方已是你的好友，去聊天吧'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 双 snackbar 叠加（提示 + 成功）各带 5s 关闭 Timer：多推一拍消化干净
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('friendRequestBlockedTip 纯函数：成功/未知错误→null，两类文案可识别', () {
    expect(
      GreetingController.friendRequestBlockedTip(ApiResponse.success('rid')),
      isNull,
    );
    expect(
      GreetingController.friendRequestBlockedTip(ApiResponse.error('网络超时')),
      isNull,
    );
    expect(
      GreetingController.friendRequestBlockedTip(
          ApiResponse.error('你们已经是好友了')),
      '对方已是你的好友，去聊天吧',
    );
    expect(
      GreetingController.friendRequestBlockedTip(
          ApiResponse.error('已发送过好友申请，请等待对方处理')),
      '已发送过好友申请，请等待对方处理',
    );
  });

  testWidgets('拒绝招呼 → 不发起好友申请', (tester) async {
    final appData = AppData();
    appData.user.value = User(id: 'me', userName: 'me');
    Get.put(appData);

    var sendCount = 0;
    c = GreetingController(
      handleGreetingImpl: (_) async => ApiResponse.success(true),
      sendFriendRequestImpl: (r) async {
        sendCount++;
        return ApiResponse.success('rid1');
      },
    );
    Get.put(c);
    c.greetings.add(
      Greeting(id: 'g1', fromUserId: 'u1', toUserId: 'me', content: '你好'),
    );
    await tester.pumpWidget(
      GetMaterialApp(home: const GreetingView()),
    );
    await tester.pumpAndSettle();

    await c.handleGreeting(c.greetings.first, 'reject');
    await tester.pumpAndSettle();

    expect(sendCount, 0);
    expect(find.text('已拒绝'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 消化 snackbar：触发自动关闭 Timer → 跑完关闭动画 → 销毁 overlay
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
