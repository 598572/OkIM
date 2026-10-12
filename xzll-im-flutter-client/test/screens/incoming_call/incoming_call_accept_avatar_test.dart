import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:permission_handler_platform_interface/permission_handler_platform_interface.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/call_offer_message.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/incoming_call/incoming_call_controller.dart';
import 'package:xzll_im_flutter_client/services/call_audio_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

/// ch7w 音视频域修复批 4（CH7W-015 被叫侧）来电接听头像透传 widget test：
/// 接听后进通话页的路由参数必须携带 callerAvatar（来电页有头像，接通后不得丢失）。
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

class _FakePermissionHandler extends PermissionHandlerPlatform {
  @override
  Future<PermissionStatus> checkPermissionStatus(Permission permission) async =>
      PermissionStatus.granted;

  @override
  Future<Map<Permission, PermissionStatus>> requestPermissions(
          List<Permission> permissions) async =>
      {for (final p in permissions) p: PermissionStatus.granted};
}

/// 空实现音效服务：绕开 AudioPlayer 平台通道
class _FakeCallAudioService extends CallAudioService {
  @override
  Future<void> startRingtone() async {}

  @override
  Future<void> stopRingtone() async {}

  @override
  Future<void> stopAll() async {}
}

class _FakeWakelockPlatform implements WakelockPlusPlatformInterface {
  @override
  bool get isMock => true;

  @override
  Future<bool> get enabled async => false;

  @override
  Future<void> toggle({required bool enable}) async {}
}

/// 捕获 videoCall 路由 arguments（接听链路透传断言）
class _ArgsCapturePage extends StatelessWidget {
  static Map<String, dynamic>? captured;

  const _ArgsCapturePage();

  @override
  Widget build(BuildContext context) {
    captured =
        ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
    return const Scaffold(body: SizedBox());
  }
}

void main() {
  late _MockIMSDKManager mockSdk;

  setUp(() {
    Get.testMode = true;
    wakelockPlusPlatformInstance = _FakeWakelockPlatform();
    Get.put<CallAudioService>(_FakeCallAudioService());
    Get.put(AppData()..user.value = User(id: '2002', userName: 'me'));
    mockSdk = _MockIMSDKManager();
    when(() => mockSdk.sendCallAnswer(
          sessionId: any(named: 'sessionId'),
          fromUserId: any(named: 'fromUserId'),
          toUserId: any(named: 'toUserId'),
        )).thenReturn(null);
    Get.put<IMSDKManager>(mockSdk);
    DioClient.dio.httpClientAdapter = _RecordingAdapter();
    final original = PermissionHandlerPlatform.instance;
    PermissionHandlerPlatform.instance = _FakePermissionHandler();
    addTearDown(() => PermissionHandlerPlatform.instance = original);
  });

  tearDown(() => Get.reset());

  testWidgets('CH7W-015 被叫接听 → 通话页路由携带 remoteAvatar（来电头像透传）',
      (tester) async {
    _ArgsCapturePage.captured = null;
    final offer = CallOfferMessage(
      sessionId: 654321,
      from: 1001,
      to: 2002,
      callType: 2,
      roomName: 'room_654321',
      fromUserName: '李四',
      fromUserAvatar: 'https://a/b.png',
      time: 0,
    );
    Get.put(IncomingCallController(offer: offer));

    await tester.pumpWidget(GetMaterialApp(
      getPages: [
        GetPage(
            name: RouterName.videoCall,
            page: () => const _ArgsCapturePage()),
      ],
      home: const Scaffold(body: SizedBox()),
    ));

    // 不 await：accept 链路含路由替换/异步权限，挂起风险由断言兜底；
    // 路由替换完成后 captured 即被 _ArgsCapturePage 写入
    Get.find<IncomingCallController>().accept();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400)); // 路由替换动画

    expect(_ArgsCapturePage.captured?['remoteAvatar'], 'https://a/b.png');
    expect(_ArgsCapturePage.captured?['isCaller'], false);
    expect(_ArgsCapturePage.captured?['mediaType'], 2);
    expect(tester.takeException(), isNull);

    // 清理：倒计时 periodic timer 需 delete 触发 onClose 取消
    if (Get.isRegistered<IncomingCallController>()) {
      Get.delete<IncomingCallController>(force: true);
    }
  });
}

/// 记录型 Dio adapter：answer 返回成功；token 返回业务数据
class _RecordingAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future? cancelFuture,
  ) async {
    Map<String, dynamic> data = {};
    if (options.path.contains('/token')) {
      data = {
        'wsUrl': 'ws://127.0.0.1:1',
        'roomName': 'room_654321',
        'token': 't',
      };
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
