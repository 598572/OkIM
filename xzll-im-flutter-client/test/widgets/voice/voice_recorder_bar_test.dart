import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:permission_handler_platform_interface/permission_handler_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:record_platform_interface/record_platform_interface.dart';
import 'package:xzll_im_flutter_client/widgets/voice/voice_recorder_bar.dart';

/// CH7W-041：录音提示浮层不再嵌入输入栏 Column 布局。
/// 修：OverlayEntry 顶层定位——录音中浮层显示在屏幕中央偏上，
/// 输入栏（按住说话按钮）高度与位置保持不变。
///
/// 布局断言：按住说话前后，按钮 GestureDetector 的 rect 完全不变
/// （修复前浮层在 Column 内参与布局，按钮被顶下 ~140px）。
class _FakePermissionHandler extends PermissionHandlerPlatform {
  @override
  Future<PermissionStatus> checkPermissionStatus(Permission permission) async =>
      PermissionStatus.granted;

  @override
  Future<Map<Permission, PermissionStatus>> requestPermissions(
    List<Permission> permissions,
  ) async => {for (final p in permissions) p: PermissionStatus.granted};
}

/// record 平台 fake：hasPermission=true、start/stop 可空跑（不碰原生通道）。
class _FakeRecordPlatform extends RecordPlatform
    with MockPlatformInterfaceMixin {
  @override
  Future<void> create(String recorderId) async {}

  @override
  Future<void> start(
    String recorderId,
    RecordConfig config, {
    required String path,
  }) async {}

  @override
  Future<Stream<Uint8List>> startStream(
    String recorderId,
    RecordConfig config,
  ) async => const Stream.empty();

  @override
  Future<String?> stop(String recorderId) async => '/tmp/fake_recording.m4a';

  @override
  Future<void> pause(String recorderId) async {}

  @override
  Future<void> resume(String recorderId) async {}

  @override
  Future<bool> isRecording(String recorderId) async => true;

  @override
  Future<bool> isPaused(String recorderId) async => false;

  @override
  Future<bool> hasPermission(String recorderId, {bool request = true}) async =>
      true;

  @override
  Future<void> dispose(String recorderId) async {}

  @override
  Future<Amplitude> getAmplitude(String recorderId) async =>
      Amplitude(current: 0, max: 0);

  @override
  Future<bool> isEncoderSupported(
    String recorderId,
    AudioEncoder encoder,
  ) async => true;

  @override
  Future<List<InputDevice>> listInputDevices(String recorderId) async => [];

  @override
  Future<void> cancel(String recorderId) async {}

  @override
  Stream<RecordState> onStateChanged(String recorderId) => const Stream.empty();
}

/// path_provider fake：getTemporaryDirectory 不依赖原生通道。
class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  @override
  Future<String?> getTemporaryPath() async => Directory.systemTemp.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    final origPermission = PermissionHandlerPlatform.instance;
    PermissionHandlerPlatform.instance = _FakePermissionHandler();
    addTearDown(() => PermissionHandlerPlatform.instance = origPermission);

    final origRecord = RecordPlatform.instance;
    RecordPlatform.instance = _FakeRecordPlatform();
    addTearDown(() => RecordPlatform.instance = origRecord);

    final origPath = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FakePathProvider();
    addTearDown(() => PathProviderPlatform.instance = origPath);
  });

  testWidgets('录音中浮层不参与布局：输入栏高度/位置不变', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: VoiceRecorderBar(onVoiceRecorded: (_, __) {})),
      ),
    );

    // 按钮 = 唯一 GestureDetector（Column 内不再有其它布局项）
    final button = find.byType(GestureDetector);
    final before = tester.getRect(button);
    expect(before.height, 48, reason: '按住说话按钮固定高 48');

    // 长按 600ms 触发 onLongPressStart → 权限/录音 fake 全绿 → 录音开始
    final gesture = await tester.startGesture(tester.getCenter(button));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(); // _startRecording async 链路完成
    await tester.pump();

    // 浮层出现（Overlay 顶层渲染，不在 Column 内）
    expect(find.text('0"'), findsOneWidget, reason: '录音秒数浮层应显示');

    // 布局断言：输入栏 rect 完全不变（修复前按钮被浮层顶下）
    final during = tester.getRect(button);
    expect(during.height, before.height, reason: '录音中按钮高度不变');
    expect(during.top, before.top, reason: '录音中按钮未被顶开（位置不变）');
    expect(during.width, before.width);

    // 松手 → 录音结束，浮层移除（时长 0 < 1s → 提示太短，无发送回调）
    await gesture.up();
    await tester.pump();
    await tester.pump();
    expect(find.text('0"'), findsNothing, reason: '松手后浮层应移除');
    expect(tester.takeException(), isNull);

    // 冲刷 SnackBar 自动关闭 Timer（说话时间太短），避免 pending timer
    await tester.pump(const Duration(seconds: 5));
  });
}
