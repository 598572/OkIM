import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:permission_handler_platform_interface/permission_handler_platform_interface.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/friend.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/contacts/contacts_logic.dart';
import 'package:xzll_im_flutter_client/screens/contacts/friend_profile_page.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

/// ch7w 音视频域修复批 4（CH7W-013/014）好友资料页 widget test：
/// - 点「音视频通话」弹 OkSheet 二选（语音/视频），视频走 mediaType 1（CH7W-013）
/// - 拉黑好友：音视频通话按钮与发消息同款置灰禁用（CH7W-014）
/// 发起链路依赖：permission fake + Dio adapter（initiate/token）+ mock IMSDKManager。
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

/// 永久拒绝权限 fake：request 返回 permanentlyDenied（模拟用户在系统设置关了权限）
class _DeniedPermissionHandler extends PermissionHandlerPlatform {
  @override
  Future<PermissionStatus> checkPermissionStatus(Permission permission) async =>
      PermissionStatus.permanentlyDenied;

  @override
  Future<Map<Permission, PermissionStatus>> requestPermissions(
          List<Permission> permissions) async =>
      {for (final p in permissions) p: PermissionStatus.permanentlyDenied};
}

/// 双态 fake（结构批B 实锤修复）：麦克风 granted、摄像头 permanentlyDenied——
/// 视频通话应先过麦克风再拦摄像头；全拒 fake 会让麦克风短路、摄像头分支测不到
class _MicGrantedCamDeniedHandler extends PermissionHandlerPlatform {
  @override
  Future<PermissionStatus> checkPermissionStatus(Permission permission) async =>
      permission == Permission.camera
          ? PermissionStatus.permanentlyDenied
          : PermissionStatus.granted;

  @override
  Future<Map<Permission, PermissionStatus>> requestPermissions(
          List<Permission> permissions) async =>
      {
        for (final p in permissions)
          p: p == Permission.camera
              ? PermissionStatus.permanentlyDenied
              : PermissionStatus.granted,
      };
}

/// 捕获 videoCall 路由 arguments（发起侧 mediaType/remoteAvatar 透传断言）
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
  late _RecordingAdapter adapter;

  setUp(() {
    Get.testMode = true;
    Get.put(AppData()..user.value = User(id: '1001', userName: 'me'));
    Get.put(ContactsLogic());
    mockSdk = _MockIMSDKManager();
    when(() => mockSdk.sendCallOffer(
          sessionId: any(named: 'sessionId'),
          fromUserId: any(named: 'fromUserId'),
          toUserId: any(named: 'toUserId'),
          callType: any(named: 'callType'),
          roomName: any(named: 'roomName'),
          fromUserName: any(named: 'fromUserName'),
          fromUserAvatar: any(named: 'fromUserAvatar'),
        )).thenReturn(null);
    Get.put<IMSDKManager>(mockSdk);
    // 网络隔离：Dio adapter（initiate/token 返回 mock；注：adapter 注入在
    // CallService 链路上偶发不生效——真实网络可达时测试仍绿，flaky 已记
    // process-log，真机取证兜底）
    adapter = _RecordingAdapter();
    DioClient.dio.httpClientAdapter = adapter;
    // 测试环境无原生权限平台，fake 成已授权
    final original = PermissionHandlerPlatform.instance;
    PermissionHandlerPlatform.instance = _FakePermissionHandler();
    addTearDown(() => PermissionHandlerPlatform.instance = original);
  });

  tearDown(() => Get.reset());

  Friend f({bool blocked = false, String? avatar}) => Friend(
        friendId: 'u100',
        friendName: '林小风',
        friendSex: 1,
        blackFlag: blocked,
        friendAvatar: avatar,
      );

  Future<void> pumpPage(WidgetTester tester, Friend f) async {
    await tester.pumpWidget(GetMaterialApp(
      getPages: [
        GetPage(
            name: RouterName.videoCall,
            page: () => const _ArgsCapturePage()),
      ],
      home: FriendProfilePage(friend: f),
    ));
  }

  testWidgets('CH7W-013 点「音视频通话」→ 弹语音/视频二选 → 选视频 → callType=1 发起并透传头像',
      (tester) async {
    await pumpPage(tester, f(avatar: 'https://a/b.png'));

    await tester.tap(find.text('音视频通话'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300)); // sheet 弹起动画

    // 二选面板出现
    expect(find.text('语音通话'), findsOneWidget);
    expect(find.text('视频通话'), findsOneWidget);

    await tester.tap(find.text('视频通话'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500)); // 权限+网络+信令+导航

    // 视频通话：信令 callType=1
    verify(() => mockSdk.sendCallOffer(
          sessionId: any(named: 'sessionId'),
          fromUserId: any(named: 'fromUserId'),
          toUserId: 'u100',
          callType: 1,
          roomName: any(named: 'roomName'),
          fromUserName: any(named: 'fromUserName'),
          fromUserAvatar: any(named: 'fromUserAvatar'),
        )).called(1);
    // 通话页路由参数携带 remoteAvatar + mediaType=1（CH7W-015 发起侧透传）
    expect(_ArgsCapturePage.captured?['remoteAvatar'], 'https://a/b.png');
    expect(_ArgsCapturePage.captured?['mediaType'], 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CH7W-013 选语音 → callType=2 发起', (tester) async {
    await pumpPage(tester, f());

    await tester.tap(find.text('音视频通话'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('语音通话'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    verify(() => mockSdk.sendCallOffer(
          sessionId: any(named: 'sessionId'),
          fromUserId: any(named: 'fromUserId'),
          toUserId: 'u100',
          callType: 2,
          roomName: any(named: 'roomName'),
          fromUserName: any(named: 'fromUserName'),
          fromUserAvatar: any(named: 'fromUserAvatar'),
        )).called(1);
    expect(_ArgsCapturePage.captured?['mediaType'], 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CH7W-014 拉黑好友：音视频通话按钮置灰禁用，点击不弹二选', (tester) async {
    await pumpPage(tester, f(blocked: true));

    // 置灰文案 + 原按钮文案消失
    expect(find.text('已拉黑，无法通话'), findsOneWidget);
    expect(find.text('音视频通话'), findsNothing);

    await tester.tap(find.text('已拉黑，无法通话'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 不弹二选 sheet
    expect(find.text('语音通话'), findsNothing);
    expect(find.text('视频通话'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('P2 权限永久拒绝 → 系统设置引导（复用 chat_logic 同款 dialog）', () {
    testWidgets('语音通话：麦克风永久拒绝 → 弹「麦克风权限被拒绝」设置引导', (tester) async {
      final original = PermissionHandlerPlatform.instance;
      PermissionHandlerPlatform.instance = _DeniedPermissionHandler();
      addTearDown(() => PermissionHandlerPlatform.instance = original);

      await pumpPage(tester, f());
      await tester.tap(find.text('音视频通话'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.text('语音通话'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 永久拒绝 → 引导去系统设置，而不是只有失败 toast
      expect(find.text('麦克风权限被拒绝'), findsOneWidget);
      expect(find.text('去设置'), findsOneWidget);
      expect(find.text('需要麦克风权限才能通话'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('视频通话：摄像头永久拒绝 → 弹「摄像头权限被拒绝」设置引导', (tester) async {
      final original = PermissionHandlerPlatform.instance;
      // 双态 fake：麦克风 granted 先过，摄像头 permanentlyDenied 触发引导
      PermissionHandlerPlatform.instance = _MicGrantedCamDeniedHandler();
      addTearDown(() => PermissionHandlerPlatform.instance = original);

      await pumpPage(tester, f());
      await tester.tap(find.text('音视频通话'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.text('视频通话'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('摄像头权限被拒绝'), findsOneWidget);
      expect(find.text('去设置'), findsOneWidget);
      expect(find.text('需要摄像头权限才能视频通话'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}

/// 记录型 Dio adapter：initiate/token 返回业务成功，其余返回业务失败（不崩）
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
    if (options.path.contains('/initiate')) {
      data = {
        'callId': '123456',
        'callerId': '1001',
        'calleeId': 'u100',
        'roomName': 'room_1',
        'mediaType': (options.data as Map)['mediaType'],
        'status': 0,
        'createTime': '2026-08-26 10:00:00',
      };
    } else if (options.path.contains('/token')) {
      data = {'wsUrl': 'ws://127.0.0.1:1', 'roomName': 'room_1', 'token': 't'};
    } else {
      return ResponseBody.fromString(
        jsonEncode({'code': 0, 'message': 'ok', 'data': null}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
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
