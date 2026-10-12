import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/remote_participant_track.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/video_call/video_call_binding.dart';
import 'package:xzll_im_flutter_client/screens/video_call/video_call_controller.dart';
import 'package:xzll_im_flutter_client/screens/video_call/video_call_view.dart';
import 'package:xzll_im_flutter_client/services/livekit_service.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

/// feat-call-group 6.3：群通话通话页宫格布局 widget test。
/// 钉住：宫格渲染（本地一格+远端每人一格）、关摄像头黑屏占位、单聊 1v1 不回归、
/// 群通话挂断走 end-group REST（不发 WebSocket 信令）、全程无红屏。
/// LiveKit 事件接线/真实渲染依赖 native，标注真机多设备验证。
void main() {
  late LiveKitService liveKit;
  late _RecordingAdapter adapter;

  setUp(() {
    // wakelock_plus 走 method channel，测试环境 fake 掉（官方 visibleForTesting 注入点，库顶层变量）
    wakelockPlusPlatformInstance = _FakeWakelockPlatform();
    // LiveKitService 真实 connect 依赖 native 且 engine 会挂长活 timer（fake async 里
    // pending timer 判失败），stub 掉 connect；宫格数据直接塞 remoteParticipantTracks
    liveKit = Get.put<LiveKitService>(_StubLiveKitService());
    Get.put(AppData());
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
    // 调大视口让 GridView 全部格子进首屏（默认 800x600 只够渲第一行）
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

  Map<String, dynamic> groupCallArguments() => {
        'wsUrl': 'ws://127.0.0.1:1',
        'token': 'test-token',
        'roomName': 'room_123',
        'remoteUserId': '',
        'remoteUserName': '测试群',
        'isCaller': true,
        'mediaType': 1,
        'sessionId': 123,
        'scene': 2,
        'groupId': '9001',
        'callId': '123',
        'groupName': '测试群',
        'memberIds': ['1002', '1003'],
      };

  Map<String, dynamic> c2cCallArguments() => {
        'wsUrl': 'ws://127.0.0.1:1',
        'token': 'test-token',
        'roomName': 'room_456',
        'remoteUserId': '1002',
        'remoteUserName': '张三',
        'isCaller': true,
        'mediaType': 1,
        'sessionId': 456,
      };

  testWidgets('群通话：本地+2 远端 → 宫格 3 格，昵称可见，无红屏', (tester) async {
    liveKit.remoteParticipantTracks.assignAll([
      const RemoteParticipantTrack(identity: '1002', name: '张三'),
      const RemoteParticipantTrack(identity: '1003', name: '李四'),
    ]);
    await pumpCallPage(tester, groupCallArguments());

    // 宫格布局存在（单聊 1v1 没有 GridView）
    expect(find.byType(GridView), findsOneWidget);
    // 本地格"我" + 两个远端昵称
    expect(find.text('我'), findsOneWidget);
    expect(find.text('张三'), findsWidgets);
    expect(find.text('李四'), findsWidgets);
    // 顶部群名
    expect(find.text('测试群'), findsOneWidget);
    expect(tester.takeException(), isNull); // 无红屏
    // 清理：群通话 connect 成功后会起计时 Timer.periodic，body 内 reset 触发 onClose 取消
    await _cleanup(tester);
  });

  testWidgets('群通话：远端关摄像头 → 黑屏占位显昵称，无红屏', (tester) async {
    liveKit.remoteParticipantTracks.assignAll([
      const RemoteParticipantTrack(
        identity: '1002',
        name: '张三',
        videoMuted: true,
      ),
    ]);
    await pumpCallPage(tester, groupCallArguments());

    expect(find.byType(GridView), findsOneWidget);
    // 关摄像头：占位居中昵称 + 左下角标签（占位头像 Column 1 次 + label 1 次）
    expect(find.text('张三'), findsNWidgets(2));
    // ch7w CH7W-015：远端占位由 CircleAvatar 图标升级为 OkAvatar（昵称字母兜底）
    expect(find.byType(OkAvatar), findsOneWidget);
    expect(tester.takeException(), isNull); // 无红屏
    await _cleanup(tester);
  });

  testWidgets('单聊：无 scene/groupId → 保持 1v1 布局不回归', (tester) async {
    await pumpCallPage(tester, c2cCallArguments());

    // 不出宫格
    expect(find.byType(GridView), findsNothing);
    // 1v1 全屏远端占位（无轨道时显昵称）：顶部栏标题 + 远端占位两处都显 remoteUserName
    expect(find.text('张三'), findsWidgets);
    expect(tester.takeException(), isNull); // 无红屏
    await _cleanup(tester);
  });

  testWidgets('群通话：点挂断 → 走 end-group REST，不发 WebSocket 通话信令', (tester) async {
    liveKit.remoteParticipantTracks.assignAll([
      const RemoteParticipantTrack(identity: '1002', name: '张三'),
    ]);
    await pumpCallPage(tester, groupCallArguments());

    await tester.tap(find.text('挂断'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // 群通话挂断语义：REST end-group（callId 上行），无 sendCallEnd 信令
    // （IMSDKManager 未注册，若走了信令分支会 Get.find 抛错 → takeException 捕到）
    expect(adapter.requests.any((r) => r.path.contains('/api/call/video/end-group')), isTrue);
    expect(
      adapter.requests
          .firstWhere((r) => r.path.contains('/api/call/video/end-group'))
          .queryParameters['callId'],
      '123',
    );
    expect(tester.takeException(), isNull); // 无红屏
    await _cleanup(tester);
  });
  testWidgets('群通话：点击格子全屏放大该成员，再点还原宫格，无红屏', (tester) async {
    liveKit.remoteParticipantTracks.assignAll([
      const RemoteParticipantTrack(identity: '1002', name: '张三'),
      const RemoteParticipantTrack(identity: '1003', name: '李四'),
    ]);
    await pumpCallPage(tester, groupCallArguments());

    // 初始无全屏浮层
    expect(find.byIcon(Icons.fullscreen_exit), findsNothing);

    // 点击李四的格子
    await tester.tap(find.text('李四').first);
    await tester.pump();

    // 出现全屏浮层(右上角还原图标 + 全屏里的李四昵称标签)
    expect(find.byIcon(Icons.fullscreen_exit), findsOneWidget);
    expect(find.text('李四'), findsAtLeastNWidgets(1));
    expect(tester.takeException(), isNull);

    // 再点浮层还原宫格
    await tester.tap(find.byIcon(Icons.fullscreen_exit));
    await tester.pump();
    expect(find.byIcon(Icons.fullscreen_exit), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

/// body 结束清理：触发 controller onClose 取消计时器，再快进消化残余动画 timer。
/// 顶层函数（main 外）——局部函数声明在 testWidgets 之后会导致前向引用编译失败。
Future<void> _cleanup(WidgetTester tester) async {
  // ch7w：Get.reset 只清注册表不触发 onClose（ringTimeout 等计时器会泄漏成 pending timer）。
  // 顺序：先卸载整棵树（route/页面销毁，Obx 不再 build）→ delete 触发 onClose 取消计时器
  // → reset 清注册表。先 delete 会因页面 Obx 仍在树中 rebuild 抛「controller not found」。
  await tester.pumpWidget(const SizedBox());
  if (Get.isRegistered<VideoCallController>()) {
    Get.delete<VideoCallController>(force: true);
  }
  Get.reset();
  await tester.pump(const Duration(seconds: 1));
}

/// LiveKitService stub：connect 不真连 native（避免 engine 长活 timer 在 fake async 里挂尾）。
/// 宫格渲染数据由测试直接 assignAll 进 remoteParticipantTracks。
class _StubLiveKitService extends LiveKitService {
  @override
  Future<bool> connect(String wsUrl, String token) async {
    // 返回 true 让 _isConnected=true、startCamera/Microphone 的 native 异常由
    // LiveKitService 内部 catch 吞掉；不调用 super.connect 避免 Room 创建。
    return true;
  }
}

/// 记录型 Dio adapter：不真正发网络请求，返回统一成功响应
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
    return ResponseBody.fromString(
      '{"code":0,"message":"ok","data":null}',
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
