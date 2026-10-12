import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/request/social/create_post_request.dart';
import 'package:xzll_im_flutter_client/screens/post/widgets/post_publish_controller.dart';

/// 朋友圈发布流程（微信级 §3.1）：逐张上传 → publish、失败中断重试。
void main() {
  final file = File('/tmp/moments_test.png');

  late PostPublishController c;
  late List<File> uploaded;
  late List<CreatePostRequest> published;

  PostPublishController build({
    List<ApiResponse<String>> uploadResults = const [],
    ApiResponse<dynamic>? publishResult,
  }) {
    uploaded = [];
    published = [];
    var i = 0;
    return PostPublishController(
      onUpload: (f) async {
        uploaded.add(f);
        final r = uploadResults.isEmpty
            ? ApiResponse.success('url${uploaded.length}')
            : uploadResults[i < uploadResults.length ? i++ : uploadResults.length - 1];
        return r;
      },
      onPublish: (req) async {
        published.add(req);
        return publishResult ?? ApiResponse.success(null);
      },
    );
  }

  setUp(() {
    c = build();
  });

  test('空内容且无图：返回 false + 错误提示，不触发上传/发布', () async {
    final ok = await c.submit();
    expect(ok, isFalse);
    expect(c.error.value, '请输入内容或添加图片');
    expect(uploaded, isEmpty);
    expect(published, isEmpty);
  });

  test('纯文本发布成功：publish 收到 content，mediaUrls 为 null', () async {
    c.contentController.text = '  今天的晚霞  ';
    final ok = await c.submit();
    expect(ok, isTrue);
    expect(published.length, 1);
    expect(published[0].content, '今天的晚霞');
    expect(published[0].mediaUrls, isNull);
    expect(uploaded, isEmpty);
  });

  test('带图发布成功：逐张上传 → publish 带全部 mediaUrls', () async {
    c.contentController.text = '九宫格';
    c.addFiles([file, file, file]);
    final ok = await c.submit();
    expect(ok, isTrue);
    expect(uploaded.length, 3);
    expect(published.length, 1);
    expect(published[0].mediaUrls, ['url1', 'url2', 'url3']);
    expect(published[0].content, '九宫格');
  });

  test('上传失败中断：后续图片不再上传，error 提示可重试', () async {
    c = build(uploadResults: [
      ApiResponse.success('ok1'),
      ApiResponse.error('图片上传失败'),
    ]);
    c.addFiles([file, file, file]);
    final ok = await c.submit();
    expect(ok, isFalse);
    expect(uploaded.length, 2, reason: '第 2 张失败后第 3 张不应继续上传');
    expect(published, isEmpty);
    expect(c.error.value, '图片上传失败');
  });

  test('上传返回空 URL 视为失败', () async {
    c = build(uploadResults: [ApiResponse(code: 1, data: '')]);
    c.addFiles([file]);
    final ok = await c.submit();
    expect(ok, isFalse);
    expect(published, isEmpty);
  });

  test('图片全传成功但发布失败：返回 false + 错误提示', () async {
    c = build(publishResult: ApiResponse.error('发布失败，请稍后重试'));
    c.contentController.text = '你好';
    c.addFiles([file]);
    final ok = await c.submit();
    expect(ok, isFalse);
    expect(uploaded.length, 1);
    expect(c.error.value, '发布失败，请稍后重试');
  });

  test('addFiles 截断到 ≤9，removeImage 按索引删除', () {
    c.addFiles(List.filled(12, file));
    expect(c.images.length, 9);
    c.removeImage(0);
    expect(c.images.length, 8);
    c.removeImage(99);
    expect(c.images.length, 8);
  });

  test('发布请求携带可见性：默认 0（仅好友可见），切 2（仅自己可见）后按所选提交', () async {
    c.contentController.text = '第一条';
    await c.submit();
    expect(published[0].visibility, 0);

    c.visibility.value = 2;
    c.contentController.text = '第二条';
    await c.submit();
    expect(published[1].visibility, 2);
  });

  test('上传中/发布中 busy 置位，重复 submit 不并发', () async {
    late PostPublishController c2;
    c2 = PostPublishController(
      onUpload: (f) async {
        expect(c2.busy, isTrue, reason: '上传中 busy 应为 true');
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return ApiResponse.success('u');
      },
      onPublish: (req) async {
        expect(c2.busy, isTrue, reason: '发布中 busy 应为 true');
        return ApiResponse.success(null);
      },
    );
    c2.addFiles([file]);
    // 上传中再 submit 应被拒绝（busy）
    final early = c2.submit();
    final second = c2.submit();
    expect(await second, isFalse);
    expect(await early, isTrue);
    c2.dispose();
  });
}
