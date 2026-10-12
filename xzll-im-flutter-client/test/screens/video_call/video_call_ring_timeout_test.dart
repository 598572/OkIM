import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/app_event.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/video_call/video_call_binding.dart';
import 'package:xzll_im_flutter_client/screens/video_call/video_call_controller.dart';
import 'package:xzll_im_flutter_client/screens/video_call/video_call_view.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/services/livekit_service.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

/// ch7w 音视频域修复批 4（CH7W-016/035/015 通话页侧）widget test：
/// - 主叫 60s 未接通 → 自动挂断 + toast「对方暂时无法接听」，接通后取消（CH7W-016）
/// - 视频/语音页未接通状态文案统一「等待对方接听…」（CH7W-035）
/// - 对端头像 OkAvatar 渲染，未传 remoteAvatar 字母兜底（CH7W-015）
class _MockIMSDKManager extends Mock implements IMSDKManager {
  // Get.put 触发 GetxController 生命周期 onStart/onDelete（InternalFinalCallback），
  // mocktail noSuchMethod 返回 null 会类型错误；构造注入空回调补非 null 实现
  @override
  InternalFinalCallback<void> get onStart =>
      InternalFinalCallback<void>(callback: () {});

  @override
  InternalFinalCallback<void> get onDelete =>
      InternalFinalCallback<void>(callback: () {});
}

void main() {
  late _RecordingAdapter adapter;
  late _MockIMSDKManager mockSdk;

  setUp(() {
    // wakelock_plus 走 method channel，测试环境 fake 掉
    wakelockPlusPlatformInstance = _FakeWakelockPlatform();
    // LiveKitService 真实 connect 依赖 native，stub 掉 connect（进房成功不真连）
    Get.put<LiveKitService>(_StubLiveKitService());
    Get.put(AppData());
    mockSdk = _MockIMSDKManager();
    // 单聊挂断链路会调 sendCallEnd（IMSDKManager.to），stub 防 MissingStubError
    when(() => mockSdk.sendCallEnd(
          sessionId: any(named: 'sessionId'),
          fromUserId: any(named: 'fromUserId'),
          toUserId: any(named: 'toUserId'),
          duration: any(named: 'duration'),
        )).thenReturn(null);
    Get.put<IMSDKManager>(mockSdk);
    adapter = _RecordingAdapter();
    DioClient.dio.httpClientAdapter = adapter;
  });

  tearDown(() async {
    Get.reset();
  });

  Future<void> pumpCallPage(
    WidgetTester tester,
    Map<String, dynamic> arguments,
  ) async {
    tester.view.physicalSize = const Size(1080, 2160);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      GetMaterialApp(
        getPages: [
          GetPage(
            name: '/',
            page: () => const Scaffold(body: SizedBox()),
          ),
          GetPage(
            name: RouterName.videoCall,
            page: () => const VideoCallView(),
            binding: VideoCallBinding(),
          ),
        ],
        initialRoute: '/',
      ),
    );
    Get.toNamed(RouterName.videoCall, arguments: arguments);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Map<String, dynamic> videoCallArguments({String? avatar}) => {
        'wsUrl': 'ws://127.0.0.1:1',
        'token': 'test-token',
        'roomName': 'room_456',
        'remoteUserId': '1002',
        'remoteUserName': '张三',
        'isCaller': true,
        'mediaType': 1,
        'sessionId': 456,
        'remoteAvatar': ?avatar,
      };

  Map<String, dynamic> voiceCallArguments({String? avatar}) => {
        'wsUrl': 'ws://127.0.0.1:1',
        'token': 'test-token',
        'roomName': 'room_456',
        'remoteUserId': '1002',
        'remoteUserName': '张三',
        'isCaller': true,
        'mediaType': 2,
        'sessionId': 456,
        'remoteAvatar': ?avatar,
      };

  testWidgets('CH7W-016 主叫 60s 未接通 → 自动挂断 + toast「对方暂时无法接听」+ end REST 上行',
      (tester) async {
    await pumpCallPage(tester, voiceCallArguments());

    // 未超时：通话页仍在
    expect(find.text('张三'), findsWidgets);
    expect(adapter.requests.any((r) => r.path.contains('/api/call/video/end')),
        isFalse);

    // 快进 61s 触发主叫未接通超时（60s）
    await tester.pump(const Duration(seconds: 61));
    await tester.pump();

    // toast 提示 + 挂断链路已上行 end REST
    expect(find.text('对方暂时无法接听'), findsOneWidget);
    expect(
        adapter.requests.any((r) => r.path.contains('/api/call/video/end')),
        isTrue);
    expect(tester.takeException(), isNull);

    // 消化 toast 定时器与路由动画，防 pending timer
    await tester.pump(const Duration(seconds: 3));
    await _cleanup(tester);
  });

  testWidgets('CH7W-016 主叫 60s 内接通（onCallAnswer）→ 超时定时器取消，不误挂断',
      (tester) async {
    await pumpCallPage(tester, voiceCallArguments());

    // 模拟对方接听（sessionId 匹配）
    AppEvent.onCallAnswer.add({'sessionId': 456});
    await tester.pump();

    // 再快进 61s：已接通 → 不挂断、不弹提示、无 end REST
    await tester.pump(const Duration(seconds: 61));
    expect(find.text('对方暂时无法接听'), findsNothing);
    expect(
        adapter.requests.any((r) => r.path.contains('/api/call/video/end')),
        isFalse);
    expect(find.text('张三'), findsWidgets);
    expect(tester.takeException(), isNull);
    await _cleanup(tester);
  });

  testWidgets('CH7W-035 视频页主叫未接通：状态文案「等待对方接听…」，无拨号中/正在连接',
      (tester) async {
    await pumpCallPage(tester, videoCallArguments());

    expect(find.text('等待对方接听…'), findsOneWidget);
    expect(find.text('拨号中...'), findsNothing);
    expect(find.text('正在连接...'), findsNothing);
    expect(tester.takeException(), isNull);
    await _cleanup(tester);
  });

  testWidgets('CH7W-035 语音页主叫未接通：状态文案「等待对方接听…」，无对方正在响铃',
      (tester) async {
    await pumpCallPage(tester, voiceCallArguments());

    expect(find.text('等待对方接听…'), findsOneWidget);
    expect(find.text('对方正在响铃…'), findsNothing);
    expect(tester.takeException(), isNull);
    await _cleanup(tester);
  });

  testWidgets('CH7W-015 语音页：传 remoteAvatar 渲染 OkAvatar 头像，无红屏',
      (tester) async {
    await pumpCallPage(
        tester, voiceCallArguments(avatar: 'https://example.com/a.png'));

    expect(find.byType(OkAvatar), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _cleanup(tester);
  });

  testWidgets('CH7W-015 语音页：未传 remoteAvatar → 字母兜底渲染，无红屏',
      (tester) async {
    await pumpCallPage(tester, voiceCallArguments());

    expect(find.byType(OkAvatar), findsOneWidget);
    // 字母兜底：昵称首字「张」
    expect(find.text('张'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _cleanup(tester);
  });

  testWidgets('CH7W-015 视频页：无远端轨道时占位用 OkAvatar（字母兜底），无红屏',
      (tester) async {
    await pumpCallPage(tester, videoCallArguments());

    expect(find.byType(OkAvatar), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _cleanup(tester);
  });
}

/// body 结束清理：先卸载整棵树（页面 Obx 不再 build），再 delete 触发 onClose 取消计时器
/// （Get.reset 只清注册表不触发 onClose，ringTimeout/duration 计时器会泄漏成 pending timer）。
Future<void> _cleanup(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  if (Get.isRegistered<VideoCallController>()) {
    Get.delete<VideoCallController>(force: true);
  }
  Get.reset();
  await tester.pump(const Duration(seconds: 1));
}

/// LiveKitService stub：connect 不真连 native（避免 engine 长活 timer 在 fake async 里挂尾）
class _StubLiveKitService extends LiveKitService {
  @override
  Future<bool> connect(String wsUrl, String token) async => true;
}

/// 记录型 Dio adapter：按路径返回统一成功响应（initiate/token 有业务数据）
class _RecordingAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = [];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future? cancelFuture,
  ) async {
    requests.add(options);
    Map<String, dynamic> data = {};
    if (options.path.contains('/initiate')) {
      data = {
        'callId': '123456',
        'callerId': '1001',
        'calleeId': '1002',
        'roomName': 'room_456',
        'mediaType': (options.data as Map)['mediaType'],
        'status': 0,
        'createTime': '2026-08-26 10:00:00',
      };
    } else if (options.path.contains('/token')) {
      data = {'wsUrl': 'ws://127.0.0.1:1', 'roomName': 'room_456', 'token': 't'};
    }
    return ResponseBody.fromString(
      jsonEncode({'code': 1, 'message': 'ok', 'data': data}),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

/// wakelock_plus 平台 fake（测试环境无 native）
class _FakeWakelockPlatform implements WakelockPlusPlatformInterface {
  @override
  bool get isMock => true;

  @override
  Future<bool> get enabled async => false;

  @override
  Future<void> toggle({required bool enable}) async {}
}
