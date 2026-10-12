import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/call_session.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/screens/call_history/call_history_controller.dart';
import 'package:xzll_im_flutter_client/screens/call_history/call_history_view.dart';

/// s-calllog 通话记录页：cl-row 照稿渲染（名字/呼入呼出/未接红/绿色回拨按钮），无红屏。
class _FakeLogic extends CallHistoryController {
  @override
  void onInit() {}

  final List<String> redials = [];

  @override
  void redial(CallSession session) {
    redials.add(session.callId);
  }
}

CallSession _s(String id, {required int mediaType, required int status}) =>
    CallSession(
      callId: id,
      callerId: status == 3 ? 'u2' : 'me',
      calleeId: status == 3 ? 'me' : 'u2',
      mediaType: mediaType,
      status: status,
      createTime: DateTime(2026, 8, 23, 21, 4),
    );

void main() {
  testWidgets('通话记录行渲染：未接红 + 绿色回拨按钮，点击回拨，无红屏', (tester) async {
    Get.testMode = true;
    Get.reset();
    final appData = Get.put(AppData());
    appData.user.value = User(id: 'me', userName: '我');
    final logic = _FakeLogic();
    Get.put<CallHistoryController>(logic);
    logic.callList.assignAll([
      _s('c1', mediaType: 2, status: 3), // 未接听
      _s('c2', mediaType: 1, status: 2), // 已结束视频
    ]);

    await tester.pumpWidget(const GetMaterialApp(home: CallHistoryView()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // 行渲染：头像首字 + 名字（NP-03：无用户信息时兜底「用户+尾号」，不再显示裸 id）
    expect(find.text('用户u2'), findsNWidgets(2)); // 两行对端均为 u2（兜底名）
    expect(find.textContaining('呼入'), findsOneWidget);
    expect(find.textContaining('呼出'), findsOneWidget);
    expect(find.textContaining('未接听'), findsOneWidget);
    expect(find.byIcon(Icons.phone), findsOneWidget); // 语音回拨按钮
    expect(find.byIcon(Icons.videocam), findsOneWidget); // 视频回拨按钮

    // 点击回拨按钮 → controller.redial 被调用
    await tester.tap(find.byIcon(Icons.phone));
    await tester.pump();
    expect(logic.redials, ['c1']);

    Get.reset();
  });
}
