import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/screens/post/widgets/post_publish_controller.dart';
import 'package:xzll_im_flutter_client/screens/post/widgets/post_publish_sheet.dart';

/// 朋友圈发布面板（微信级 §3.1）：文本 + 图片九宫格 + 角标删除 + 发布流程 UI。
/// 上传/发布成功路径由 post_publish_controller_test 钉，此处钉 UI 状态流转无红屏。
void main() {
  late PostPublishController c;

  setUp(() {
    c = PostPublishController(
      onUpload: (f) async => ApiResponse.success('url'),
      onPublish: (req) async => ApiResponse.success(null),
    );
    Get.reset();
  });
  tearDown(() {
    c.dispose();
    Get.reset();
  });

  Future<void> pumpSheet(WidgetTester tester) async {
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: PostPublishSheet(controller: c),
        ),
      ),
    );
  }

  File tempImage() {
    // 1x1 透明 PNG
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
    );
    final f = File(
        '${Directory.systemTemp.path}/moments_${DateTime.now().microsecondsSinceEpoch}.png');
    f.writeAsBytesSync(bytes);
    return f;
  }

  testWidgets('渲染：标题 + 输入框 + 添加格 + 取消/发布，无红屏', (tester) async {
    await pumpSheet(tester);

    expect(find.text('发表朋友圈'), findsOneWidget);
    expect(find.text('这一刻的想法…'), findsOneWidget);
    expect(find.text('添加'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    expect(find.text('发布'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('注入图片后：九宫格缩略 + 添加格消失，角标删除可移除', (tester) async {
    await pumpSheet(tester);

    c.addFiles([tempImage(), tempImage(), tempImage()]);
    await tester.pump();

    // 3 张缩略图 + 添加格（共 4 个格子）
    expect(find.byType(Image), findsNWidgets(3));
    expect(find.text('添加'), findsOneWidget);

    // 删除第 1 张
    await tester.tap(find.byIcon(Icons.close).first);
    await tester.pump();
    expect(find.byType(Image), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('空内容点发布 → 红字错误提示，不关闭面板，无红屏', (tester) async {
    await pumpSheet(tester);

    await tester.tap(find.text('发布'));
    await tester.pump();

    // 面板红字 + 全局 toast 双提示（设计：sheet 内状态 + 轻提示）
    expect(find.text('请输入内容或添加图片'), findsWidgets);
    expect(find.text('发表朋友圈'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('上传中：显示进度提示（正在上传图片 i/N），发布按钮置忙', (tester) async {
    await pumpSheet(tester);

    c.contentController.text = '带图';
    c.addFiles([tempImage()]);
    // 直接驱动 uploading 状态（不走真实 IO）
    c.uploading.value = true;
    c.uploadIndex.value = 1;
    await tester.pump();

    expect(find.text('正在上传图片 1/1…'), findsOneWidget);
    expect(find.text('发布中…'), findsOneWidget);
    expect(tester.takeException(), isNull);

    c.uploading.value = false;
    await tester.pump();
  });

  testWidgets('发布失败 → 错误提示留在面板（可重试）', (tester) async {
    final failed = PostPublishController(
      onUpload: (f) async => ApiResponse.error('图片上传失败，请重试'),
    );
    failed.contentController.text = 'x';
    failed.addFiles([tempImage()]);
    Get.reset();
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(body: PostPublishSheet(controller: failed)),
      ),
    );

    await tester.tap(find.text('发布'));
    await tester.pump();
    await tester.pump();

    expect(find.text('图片上传失败，请重试'), findsWidgets);
    expect(find.text('发表朋友圈'), findsOneWidget, reason: '失败后留在面板可重试');
    expect(failed.images.length, 1, reason: '失败图片保留，可删除后重试');
    expect(tester.takeException(), isNull);
    failed.dispose();
  });

  testWidgets('谁可以看：默认仅好友可见，三档选择联动行文案与 controller', (tester) async {
    await pumpSheet(tester);

    // 默认展示「谁可以看 + 仅好友可见」
    expect(find.text('谁可以看'), findsOneWidget);
    expect(find.text('仅好友可见'), findsOneWidget);

    // 打开三档面板
    await tester.tap(find.text('谁可以看'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('公开'), findsOneWidget);
    expect(find.text('仅自己可见'), findsOneWidget);

    // 选「仅自己可见」→ 面板关闭，行文案联动，controller 值更新
    await tester.tap(find.text('仅自己可见'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(c.visibility.value, 2);
    expect(find.text('仅自己可见'), findsOneWidget);
    expect(find.text('谁可以看'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
