import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/services/save_media_service.dart';
import 'package:xzll_im_flutter_client/widgets/media/fullscreen_media_viewer.dart';
import 'package:xzll_im_flutter_client/widgets/media/immersive_image_viewer.dart';

/// CH7W-064：大图保存到相册——查看器存图入口守卫。
///
/// 平台通道（gal）在测试环境不可用：注入 fileResolverOverride 抛错走
/// 失败路径。钉三件事：按钮存在（图片模式）、视频模式无该按钮、
/// 点击错误路径收敛为 toast 不红屏（不再假成功）。
void main() {
  Get.testMode = true;

  setUp(() {
    // 测试缝：跳过 HTTP 缓存（真实网络 + 重试定时器在 widget test 不可控）
    SaveMediaService.fileResolverOverride = (_) async => throw Exception('no-net');
  });
  tearDown(() {
    SaveMediaService.fileResolverOverride = null;
  });

  /// 点保存并走完 OkToast 2s 定时器 + 销毁树（不留 pending timer）
  Future<void> tapSaveAndDrain(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.save_alt));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2200));
    expect(tester.takeException(), isNull, reason: '失败路径必须收敛为 toast，不得红屏');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  group('FullscreenMediaViewer 存图入口', () {
    testWidgets('图片模式：顶栏提供保存按钮，失败走 toast 不崩溃', (tester) async {
      await tester.pumpWidget(const GetMaterialApp(
        home: FullscreenMediaViewer(mediaUrls: ['http://x/a.jpg']),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byIcon(Icons.save_alt), findsOneWidget,
          reason: '图片大图必须提供保存到相册入口（CH7W-064 真实现）');
      await tapSaveAndDrain(tester);
    });

    testWidgets('视频模式：同样提供保存按钮（微信语义，走 saveVideo）', (tester) async {
      await tester.pumpWidget(const GetMaterialApp(
        home: FullscreenMediaViewer(
            mediaUrls: ['http://x/v.mp4'], isVideo: true),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byIcon(Icons.save_alt), findsOneWidget,
          reason: 'CH7W-064 补全：视频也可保存到相册（Gal.putVideo）');
      await tapSaveAndDrain(tester);
    });
  });

  group('ImmersiveImageViewer 存图入口', () {
    testWidgets('提供保存按钮且不影响关闭键，失败走 toast 不崩溃', (tester) async {
      await tester.pumpWidget(const GetMaterialApp(
        home: Scaffold(body: ImmersiveImageViewer(url: 'http://x/a.jpg')),
      ));
      await tester.pump();

      expect(find.byIcon(Icons.save_alt), findsOneWidget);
      expect(find.byIcon(Icons.close), findsOneWidget,
          reason: '关闭键必须仍在（CH7W-061 常驻语义）');
      await tapSaveAndDrain(tester);
    });
  });

  group('SaveMediaService 纯路径决策', () {
    test('fileResolverOverride 返回 null → 抛错进失败分支（不假成功）', () async {
      SaveMediaService.fileResolverOverride = (_) async => null;
      await SaveMediaService.saveImage('http://x/a.jpg');
      // 无未捕获异常即通过（失败分支内部已 catch → toast）
    });

    test('缩略图缓存不作保存源（真机实锤根因）：thumbnails 路径必须走 URL 解析',
        () async {
      final thumb = File('/tmp/media_cache/thumbnails/abc.bin');
      await thumb.create(recursive: true);
      await thumb.writeAsBytes([1, 2, 3]);
      var resolverHit = false;
      SaveMediaService.fileResolverOverride = (_) async {
        resolverHit = true;
        return null;
      };
      // 缩略图无扩展名且低清——直用会 GalException/UNEXPECTED（K70 实锤）
      await SaveMediaService.saveImage('http://x/a.jpg', localPath: thumb.path);
      expect(resolverHit, isTrue,
          reason: 'thumbnails 路径不得直用，必须走原图 URL 解析');
    });

    test('无扩展名本地路径不作保存源：.bin 无 MIME 信息', () async {
      final noExt = File('/tmp/okim_noext_file.bin');
      await noExt.writeAsBytes([1, 2, 3]);
      var resolverHit = false;
      SaveMediaService.fileResolverOverride = (_) async {
        resolverHit = true;
        return null;
      };
      await SaveMediaService.saveImage('http://x/a.jpg', localPath: noExt.path);
      expect(resolverHit, isTrue, reason: 'gal 依扩展名定 MIME，无扩展名不可直存');
    });
  });
}
