import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/user_search_result.dart';
import 'package:xzll_im_flutter_client/screens/friend/scan/scan_controller.dart';
import 'package:xzll_im_flutter_client/screens/friend/scan/scan_view.dart';

void main() {
  testWidgets('扫码页在无相机环境（注入占位 scanner）不崩溃', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ScanView(
          controller: TestScanController(),
          scanner: const ColoredBox(color: Colors.black),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('将二维码放入取景框内，即可自动扫描'), findsOneWidget);
  });

  testWidgets('识别成功：底部白卡结果（类型标签/名字/来源 + 双按钮），无红屏', (tester) async {
    final ctl = TestScanController();
    ctl.result.value = UserSearchResult(
      userId: 'u9',
      userName: 'baiman',
      userFullName: '白小满',
      friendStatus: 0,
      canSendRequest: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ScanView(
          controller: ctl,
          scanner: const ColoredBox(color: Colors.black),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    expect(find.text('二维码 · 好友名片'), findsOneWidget);
    expect(find.text('白小满'), findsOneWidget);
    expect(find.textContaining('来源 二维名片'), findsOneWidget);
    expect(find.text('添加到通讯录'), findsOneWidget);
    expect(find.text('重新扫描'), findsOneWidget);
    // 出结果后取景提示隐藏
    expect(find.text('将二维码放入取景框内，即可自动扫描'), findsNothing);
  });

  testWidgets('重新扫描：清结果卡恢复取景提示', (tester) async {
    final ctl = TestScanController();
    ctl.result.value = UserSearchResult(
      userId: 'u9',
      userName: 'baiman',
      friendStatus: 0,
      canSendRequest: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ScanView(
          controller: ctl,
          scanner: const ColoredBox(color: Colors.black),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('重新扫描'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('将二维码放入取景框内，即可自动扫描'), findsOneWidget);
    expect(find.text('添加到通讯录'), findsNothing);
  });

  testWidgets('已是好友（friendStatus=1）：主按钮显示「发消息」而非「添加到通讯录」', (tester) async {
    final ctl = TestScanController();
    ctl.result.value = UserSearchResult(
      userId: 'u9',
      userName: 'baiman',
      userFullName: '白小满',
      friendStatus: 1,
      canSendRequest: false,
    );
    ctl.alreadyFriend.value = true;
    await tester.pumpWidget(
      MaterialApp(
        home: ScanView(
          controller: ctl,
          scanner: const ColoredBox(color: Colors.black),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('发消息'), findsOneWidget);
    expect(find.text('添加到通讯录'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

/// 测试桩：绕过真实 ScanController 的服务依赖
class TestScanController extends ScanController {
  TestScanController() : super(searchExecutor: null);

  @override
  Future<void> handleContent(String content) async {}
}
