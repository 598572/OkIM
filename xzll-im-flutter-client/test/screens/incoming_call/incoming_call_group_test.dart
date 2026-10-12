import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';
import 'package:xzll_im_flutter_client/models/domain/call_offer_message.dart';
import 'package:xzll_im_flutter_client/screens/incoming_call/incoming_call_controller.dart';
import 'package:xzll_im_flutter_client/screens/incoming_call/incoming_call_view.dart';
import 'package:xzll_im_flutter_client/services/call_audio_service.dart';

class _FakeWakelockPlatform extends WakelockPlusPlatformInterface {
  @override
  Future<void> toggle({required bool enable}) async {}

  @override
  Future<bool> get enabled async => false;
}

/// 空实现音效服务：绕开 AudioPlayer 平台通道（mock 无法拦截 GetX 生命周期回调）
class FakeCallAudioService extends CallAudioService {
  @override
  Future<void> startRingtone() async {}

  @override
  Future<void> stopRingtone() async {}

  @override
  Future<void> stopAll() async {}
}

/// feat-call-group 7.2/7.4：来电页群通话展示 widget test。
/// 钉住：群通话展示群名+「XX 邀请你加入群通话（N 人）」、单聊来电 UI 不回归、无红屏。
/// （接听/拒接 REST 链路属真机四源取证范围，此处钉 UI 渲染与并发不串线的行为位）
void main() {
  setUpAll(() {
    // 测试环境无原生 wakelock 插件，替换平台实现避免 MissingPluginException
    wakelockPlusPlatformInstance = _FakeWakelockPlatform();
  });

  setUp(() {
    Get.testMode = true;
    Get.put<CallAudioService>(FakeCallAudioService());
  });

  tearDown(() {
    Get.reset();
  });

  /// 周期计时器必须在测试体内销毁（timer 不变量校验先于 tearDown 执行）
  Future<void> pumpView(WidgetTester tester, CallOfferMessage offer) async {
    Get.put(IncomingCallController(offer: offer));
    await tester.pumpWidget(const MaterialApp(home: IncomingCallView()));
    await tester.pump();
  }

  void disposeController() {
    if (Get.isRegistered<IncomingCallController>()) {
      Get.delete<IncomingCallController>(force: true);
    }
  }

  CallOfferMessage groupOffer() => CallOfferMessage(
    sessionId: 123456,
    from: 1001,
    to: 2002,
    callType: 1,
    roomName: 'room_123456',
    fromUserName: '张三',
    time: 0,
    groupId: '9001',
    scene: 2,
    groupName: '产品交流群',
    inviteeCount: 5,
  );

  CallOfferMessage c2cOffer() => CallOfferMessage(
    sessionId: 654321,
    from: 1001,
    to: 2002,
    callType: 2,
    roomName: 'room_654321',
    fromUserName: '李四',
    time: 0,
  );

  testWidgets('群通话来电：展示群通话标签+群名+邀请文案，无红屏', (tester) async {
    await pumpView(tester, groupOffer());

    expect(find.text('群视频通话'), findsOneWidget);
    expect(find.text('产品交流群'), findsOneWidget);
    expect(find.text('张三 邀请你加入群通话（5 人）'), findsOneWidget);
    // 不展示单聊语义的来电者主标题
    expect(find.text('张三'), findsNothing);
    // 操作按钮在位
    expect(find.text('拒绝'), findsOneWidget);
    expect(find.text('接听'), findsOneWidget);
    expect(tester.takeException(), isNull); // 无红屏
    disposeController();
  });

  testWidgets('单聊来电 UI 不回归：仍展示来电者名+来电标签', (tester) async {
    await pumpView(tester, c2cOffer());

    expect(find.text('语音通话来电'), findsOneWidget);
    expect(find.text('李四'), findsOneWidget);
    // 不出现群通话元素
    expect(find.byIcon(Icons.groups), findsNothing);
    expect(find.textContaining('邀请你加入群通话'), findsNothing);
    expect(tester.takeException(), isNull); // 无红屏
    disposeController();
  });

  testWidgets('群通话来电倒计时正常走秒（Obx 生命周期不红屏）', (tester) async {
    await pumpView(tester, groupOffer());
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('响铃中 29s'), findsOneWidget);
    expect(tester.takeException(), isNull);
    disposeController();
  });
}
