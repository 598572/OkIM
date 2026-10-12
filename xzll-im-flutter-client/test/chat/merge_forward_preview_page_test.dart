import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:xzll_im_flutter_client/screens/chat/merge_forward_preview_page.dart';
import 'package:xzll_im_flutter_client/widgets/media/immersive_image_viewer.dart';
import 'package:xzll_im_flutter_client/widgets/media/video_player_screen.dart';
import 'package:xzll_im_flutter_client/widgets/voice/voice_player.dart';

/// video_player 平台通道假实现：widget test 里 VideoPlayerScreen 能正常初始化。
/// 关键点：createWithOptions 后必须异步发一个 initialized 事件，
/// 否则 VideoPlayerController._isInitialized 永远 false、页面卡加载态。
class _FakeVideoPlatform extends VideoPlayerPlatform {
  final _events = StreamController<VideoEvent>.broadcast();

  void emitInitialized() {
    _events.add(VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 3),
      size: const Size(1920, 1080),
    ));
  }

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    scheduleMicrotask(emitInitialized);
    return 0;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events.stream;

  @override
  Future<void> dispose(int playerId) async {}

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> play(int playerId) async {}

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {}

  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.expand();
}


/// 合并转发详情页：
/// 修复前 type 读 msg['type'] 恒为 null → 一律按文本渲染 → 非文字消息泄漏原始 JSON。
/// 修复后兼容服务端 msgFormat / 客户端 msgType，各类型显示真实形态。
void main() {
  testWidgets('服务端 msgFormat=4 图片条目显示 [图片]，不泄漏 JSON', (tester) async {
    final messages = [
      {
        'nickname': '张三',
        'content': jsonEncode({'url': 'http://x/1.png'}),
        'msgFormat': 4,
      },
      {'nickname': '李四', 'content': '早上好'},
    ];
    await tester.pumpWidget(
      GetMaterialApp(home: MergeForwardPreviewPage(messages: messages)),
    );
    // 等待缩略图网络请求失败 → errorBuilder 兜底到 [图片] 摘要
    await tester.pumpAndSettle();

    // 图片条目 → 真实形态 [图片]（缩略图加载失败 fallback 到摘要）
    expect(find.text('[图片]'), findsWidgets);
    // 文本条目 → 原文
    expect(find.text('早上好'), findsOneWidget);
    // 原始 JSON 绝不出现
    expect(find.textContaining('http://x/1.png'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('客户端本地构造 msgType=2 语音条目显示时长胶囊（走查8轮：可点击播放）', (tester) async {
    final messages = [
      {
        'nickname': '王五',
        'content': jsonEncode({'duration': 8, 'url': 'a.m4a'}),
        'msgType': 2,
      },
    ];
    await tester.pumpWidget(
      GetMaterialApp(home: MergeForwardPreviewPage(messages: messages)),
    );

    // 时长胶囊显示 8"；原始 URL 不泄漏
    expect(find.text('8"'), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    expect(find.textContaining('a.m4a'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('服务端 msgFormat=6 文件条目显示 [文件] 文件名', (tester) async {
    final messages = [
      {
        'nickname': '赵六',
        'content': jsonEncode({'fileName': '季度报告.pdf', 'fileSize': 20480}),
        'msgFormat': 6,
      },
    ];
    await tester.pumpWidget(
      GetMaterialApp(home: MergeForwardPreviewPage(messages: messages)),
    );

    expect(find.text('[文件] 季度报告.pdf'), findsOneWidget);
    expect(find.textContaining('fileSize'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('emoji 昵称条目头像显示完整首个 emoji，无异常（CH7W-017）', (tester) async {
    final messages = [
      {'nickname': '😀😀', 'content': '早上好'},
    ];
    await tester.pumpWidget(
      GetMaterialApp(home: MergeForwardPreviewPage(messages: messages)),
    );
    // 修复前 nickname[0] 截出半个 emoji；修复后 characters.first 完整显示
    expect(find.text('😀'), findsOneWidget);
    expect(find.text('早上好'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('CH7W-050 收尾批（媒体交互三缺陷）', () {
    testWidgets('视频条目点击跳视频播放页，不再放大封面静帧', (tester) async {
      VideoPlayerPlatform.instance = _FakeVideoPlatform();
      final messages = [
        {
          'nickname': '张三',
          'content': jsonEncode(
              {'url': 'http://x/v.mp4', 'thumbnail': 'http://x/t.jpg'}),
          'msgFormat': 5,
        },
      ];
      await tester.pumpWidget(
        GetMaterialApp(home: MergeForwardPreviewPage(messages: messages)),
      );
      await tester.pumpAndSettle();

      // 封面有播放角标（微信语义：缩略图 + ▶）
      expect(find.byIcon(Icons.play_circle_fill), findsOneWidget);

      await tester.tap(find.byKey(const Key('mf_media_0')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(VideoPlayerScreen), findsOneWidget,
          reason: '点视频必须进播放器，而不是把封面当图片放大');
    });

    testWidgets('语音播放中图标切换为暂停（状态驱动视觉反馈）', (tester) async {
      final messages = [
        {
          'nickname': '王五',
          'content': jsonEncode({'duration': 8, 'url': 'a.m4a'}),
          'msgFormat': 2,
          'msgId': 'm-voice-0',
        },
      ];
      await tester.pumpWidget(
        GetMaterialApp(home: MergeForwardPreviewPage(messages: messages)),
      );
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);

      // 模拟 VoicePlayer 单例进入播放态 → 条目必须有可见反馈
      final player = VoicePlayer();
      player.playingMsgId.value = 'm-voice-0';
      player.playing.value = true;
      await tester.pump();

      expect(find.byIcon(Icons.pause), findsOneWidget,
          reason: '播放中必须从 ▶ 切换为 ⏸，否则用户以为「点了没反应」');
      expect(tester.takeException(), isNull);
    });

    testWidgets('图片点击进沉浸式查看器加载原图，而非缩略图', (tester) async {
      final messages = [
        {
          'nickname': '张三',
          'content': jsonEncode({'url': 'http://x/origin.png', 'thumbnail': 'http://x/thumb.png'}),
          'msgFormat': 4,
        },
      ];
      await tester.pumpWidget(
        GetMaterialApp(home: MergeForwardPreviewPage(messages: messages)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('mf_media_0')));
      await tester.pumpAndSettle();

      final viewer =
          tester.widget<ImmersiveImageViewer>(find.byType(ImmersiveImageViewer));
      expect(viewer.url, 'http://x/origin.png',
          reason: '全屏放大必须切原图 URL——缩略图本身低清，放大会「没到最大」（真机日志实锤：此前请求全打 chat/thumbnails/*）');
    });
  });
}
