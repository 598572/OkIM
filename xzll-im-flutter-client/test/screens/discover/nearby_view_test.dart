import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/social/nearby_user.dart';
import 'package:xzll_im_flutter_client/screens/discover/nearby/nearby_controller.dart';
import 'package:xzll_im_flutter_client/screens/discover/nearby/nearby_view.dart';

/// 附近的人（片 3 照稿 s-nearby）：
/// 雷达头部（标题文案）、性别 chips 筛选、near-card（昵称/距离/签名/打招呼/
/// 在线点）、点头像弹陌生人资料卡、打招呼→「已打招呼」disabled。
///
/// 雷达 sweep/blip 为周期动画控制器：只用 pump 不用 pumpAndSettle，
/// 每个用例结束 pumpWidget(SizedBox()) 销毁。
void main() {
  late NearbyController c;

  setUp(Get.reset);
  tearDown(Get.reset);

  Future<void> pumpNearby(WidgetTester tester) async {
    // 测试环境无定位插件：注入「定位失败」provider，绕开权限/Geolocator 通道
    c = NearbyController(
      locationProvider: () async => null,
      lastKnownProvider: () async => null,
      reporter: (lng, lat) async => true,
    );
    Get.put(c);
    await tester.pumpWidget(GetMaterialApp(home: const NearbyView()));
    await tester.pump();
    // pump(duration) 推进 fake clock 让 Dio mock 400 完成（fetch 默认实现走 Dio）
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('AppBar 入口：收到的招呼图标 + 未处理数红点（>0 显示，0 隐藏）', (tester) async {
    await pumpNearby(tester);

    // 初始 unhandledGreetings=0：图标在、红点不在
    expect(find.byIcon(Icons.waving_hand_outlined), findsOneWidget);
    expect(find.text('2'), findsNothing);

    // 有未处理招呼 → 红点显示数量
    c.unhandledGreetings(2);
    await tester.pump();
    expect(find.text('2'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 清零 → 红点隐藏
    c.unhandledGreetings(0);
    await tester.pump();
    expect(find.text('2'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('雷达头部：正在寻找附近 50 公里内的朋友 + 距离/性别 chips', (tester) async {
    await pumpNearby(tester);

    expect(find.textContaining('正在寻找附近'), findsOneWidget);
    expect(find.textContaining('50 公里'), findsOneWidget);
    // 距离档位 chips（1/5/10/50km，默认 50km）
    expect(find.text('1km'), findsOneWidget);
    expect(find.text('5km'), findsOneWidget);
    expect(find.text('10km'), findsOneWidget);
    expect(find.text('50km'), findsOneWidget);
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('男'), findsOneWidget);
    expect(find.text('女'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('首屏加载失败 → 失败态（加载失败 + 重试），无红屏', (tester) async {
    await pumpNearby(tester);

    expect(find.text('加载失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('附近无人（有定位）→ 完整空态 + 引导开启定位按钮', (tester) async {
    await pumpNearby(tester);

    c.loadFailed.value = false;
    c.noLocation.value = false;
    await tester.pump();

    expect(find.text('附近暂时没有其他用户'), findsOneWidget);
    expect(find.text('换个距离或过会儿再来看看'), findsOneWidget);
    expect(find.text('开启定位'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('定位彻底失败 → 「无法获取定位」空态 + 引导开启定位按钮', (tester) async {
    await pumpNearby(tester);

    c.loadFailed.value = false;
    // pumpNearby 注入的定位 provider 返回 null，且测试环境无 lastKnown 插件
    await tester.pump();

    expect(c.noLocation.value, isTrue);
    expect(find.text('无法获取定位'), findsOneWidget);
    expect(find.text('请检查定位权限后重试'), findsOneWidget);
    expect(find.text('开启定位'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('near-card：昵称/距离/签名/打招呼按钮/活跃时间', (tester) async {
    await pumpNearby(tester);

    c.loadFailed.value = false;
    c.users.add(
      NearbyUser(
        userId: 'u1',
        nickname: 'Summer 夏',
        distance: 0.3,
        sign: '爱徒步 · 坐标软件园',
        isNew: true,
        lastActiveAt: DateTime.now().subtract(const Duration(hours: 19)),
      ),
    );
    await tester.pump();

    expect(find.text('Summer 夏'), findsOneWidget);
    expect(find.text('0.3km'), findsOneWidget);
    expect(find.text('爱徒步 · 坐标软件园'), findsOneWidget);
    expect(find.text('打招呼'), findsOneWidget);
    expect(find.text('19 小时前'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('性别筛选：切「女」仅展示女性用户', (tester) async {
    await pumpNearby(tester);

    c.loadFailed.value = false;
    c.users.addAll([
      NearbyUser(userId: 'u1', nickname: '阿哲', distance: 0.8, gender: '男'),
      NearbyUser(userId: 'u2', nickname: '薄荷凉', distance: 1.5, gender: '女'),
    ]);
    await tester.pump();
    expect(find.text('阿哲'), findsOneWidget);
    expect(find.text('薄荷凉'), findsOneWidget);

    await tester.tap(find.text('女'));
    await tester.pump();

    expect(find.text('阿哲'), findsNothing);
    expect(find.text('薄荷凉'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('点头像 → 陌生人资料卡（72 头像/距离/关闭/打招呼双按钮）', (tester) async {
    await pumpNearby(tester);

    c.loadFailed.value = false;
    c.users.add(
      NearbyUser(userId: 'u1', nickname: 'Summer 夏', distance: 0.3, sign: '爱徒步'),
    );
    await tester.pump();

    await tester.tap(find.text('Summer 夏'));
    await tester.pump();

    expect(find.text('关闭'), findsOneWidget);
    expect(find.text('打招呼'), findsNWidgets(2)); // 资料卡 + 列表卡
    expect(find.text('爱徒步'), findsWidgets);
    expect(tester.takeException(), isNull);

    // 关闭资料卡
    await tester.tap(find.text('关闭'));
    await tester.pump();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('打招呼成功 → 按钮翻「已打招呼」disabled 态（本地 greeted 状态）', (tester) async {
    await pumpNearby(tester);

    c.loadFailed.value = false;
    c.users.add(NearbyUser(userId: 'u1', nickname: 'Summer 夏', distance: 0.3));
    await tester.pump();

    // 模拟接口成功：直接置 greeted（网络在测试环境不可用）
    c.greeted.add('u1');
    await tester.pump();

    expect(find.text('已打招呼'), findsOneWidget);
    expect(find.text('打招呼'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
