import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_controller.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_group.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_join_request.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_service.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_view.dart';

/// 可控桩：同城 1 个（未加入）+ 兴趣 1 个（已加入）+ 1 个待审
class _FakePlazaService extends PlazaService {
  _FakePlazaService({this.mine});

  final List<PlazaJoinRequest>? mine;

  @override
  Future<ApiResponse<List<PlazaGroup>>> listGroups() async {
    return ApiResponse.success(const [
      PlazaGroup(groupId: 'g1', groupName: '深圳 · 周末徒步群', memberCount: 128, category: 'city', onlineCount: 32),
      PlazaGroup(groupId: 'g2', groupName: '游戏开黑基地', memberCount: 356, category: 'interest', joined: true),
      PlazaGroup(groupId: 'g3', groupName: '深夜读书会', memberCount: 58, category: 'interest'),
    ]);
  }

  @override
  Future<ApiResponse<List<PlazaJoinRequest>>> myJoinRequests() async {
    return ApiResponse.success(mine ?? const []);
  }

  @override
  Future<ApiResponse<void>> join(String groupId, {String? message}) async {
    return ApiResponse.success(null);
  }
}

/// 群广场页面 widget 测试（D4 + 审核制）：分组 + 群卡 + 三态按钮 + toast + 无红屏
void main() {
  setUp(() {
    Get.testMode = true;
    Get.put(PlazaController(service: _FakePlazaService()));
  });

  tearDown(() {
    Get.reset();
  });

  Future<void> pumpPlaza(WidgetTester tester) async {
    await tester.pumpWidget(
      const GetMaterialApp(
        home: PlazaView(),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('分组渲染：同城群组/兴趣圈子 + 群卡信息，无红屏', (tester) async {
    await pumpPlaza(tester);

    expect(tester.takeException(), isNull);
    expect(find.textContaining('找到你的搭子'), findsOneWidget);
    expect(find.text('同城群组'), findsOneWidget);
    expect(find.text('深圳 · 周末徒步群'), findsOneWidget);
    expect(find.text('游戏开黑基地'), findsOneWidget);
    expect(find.textContaining('128 位成员'), findsOneWidget);
    expect(find.textContaining('32 在线'), findsOneWidget);
    // 按钮态：g1/g3 加入（两个可申请群）/ g2 已加入
    expect(find.text('加入'), findsNWidgets(2));
    expect(find.text('已加入'), findsOneWidget);
  });

  testWidgets('点击加入：toast 申请已发送 + 按钮变「申请中」，无红屏', (tester) async {
    await pumpPlaza(tester);

    await tester.tap(find.text('加入').first);
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('申请已发送，等待群主确认'), findsOneWidget);
    expect(find.text('申请中'), findsOneWidget);
    expect(find.text('加入'), findsOneWidget);
  });

  testWidgets('点击已加入：toast 你已加入该群，无红屏', (tester) async {
    await pumpPlaza(tester);

    await tester.tap(find.text('已加入'));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('你已加入该群'), findsOneWidget);
  });

  testWidgets('mine 待审申请：进页渲染「申请中」按钮（禁重复提交）', (tester) async {
    Get.reset();
    Get.put(PlazaController(
      service: _FakePlazaService(mine: const [
        PlazaJoinRequest(requestId: 'r3', groupId: 'g3', status: 0),
      ]),
    ));
    await pumpPlaza(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('申请中'), findsOneWidget);
    // 点击申请中：只 toast 不重复提交
    await tester.tap(find.text('申请中'));
    await tester.pump();
    expect(find.text('已提交申请，等待群主确认'), findsOneWidget);
  });
}
