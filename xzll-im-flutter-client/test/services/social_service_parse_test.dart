import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

/// review P1-1 回归：uploadImage 成功响应 data 是
/// `{url, contentJson, msgFormat, ...}` 对象——曾直接 `data.toString()`
/// 得到整串垃圾入库（发图假成功 + 数据污染）。必须取 url 字段。
void main() {
  /// 用请求拦截器直接 resolve 伪造响应，绕开真实网络。
  InterceptorsWrapper resolveWith(dynamic data) {
    return InterceptorsWrapper(
      onRequest: (options, handler) {
        handler.resolve(
          Response(
            requestOptions: options,
            statusCode: 200,
            data: data,
          ),
        );
      },
    );
  }

  Future<void> installInterceptor(InterceptorsWrapper interceptor) async {
    DioClient.dio.interceptors.insert(0, interceptor);
    addTearDown(() => DioClient.dio.interceptors.remove(interceptor));
  }

  // uploadImage 走 MultipartFile.fromFile：文件必须真实存在，否则抛异常进 catch
  late final File file;
  setUpAll(() async {
    file = File('/tmp/ch7w-upload-test.jpg');
    await file.writeAsBytes(List<int>.filled(8, 1));
  });

  group('social_service.uploadImage 解析（P1-1）', () {
    test('data 为 {url,...} 对象 → 返回 url 字符串（非整串 toString）', () async {
      await installInterceptor(resolveWith({
        'code': 1,
        'data': {
          'url': '1/upload/xxx.jpg',
          'contentJson': '{"type":4}',
          'msgFormat': 4,
          'fileName': 'xxx.jpg',
          'fileSize': 1024,
          'thumbnailUrl': '1/upload/xxx_thumb.jpg',
        },
      }));

      final result = await SocialService().uploadImage(file);
      expect(result.success, isTrue);
      expect(result.data, '1/upload/xxx.jpg');
      // 关键：不得包含整串 map toString 特征（contentJson/msgFormat 等）
      expect(result.data, isNot(contains('msgFormat')));
      expect(result.data, isNot(contains('{url')));
    });

    test('data 为 {无 url 字段} 对象 → 成功但返回空串（不崩）', () async {
      await installInterceptor(
          resolveWith({'code': 1, 'data': {'contentJson': '{}'}}));

      final result = await SocialService().uploadImage(file);
      expect(result.success, isTrue);
      expect(result.data, '');
    });

    test('业务失败 code!=1 → 返回错误信息', () async {
      await installInterceptor(
          resolveWith({'code': -1, 'msg': '文件大小超限'}));

      final result = await SocialService().uploadImage(file);
      expect(result.success, isFalse);
      expect(result.message, '文件大小超限');
    });
  });
}
