import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/services/friend_service.dart';

/// REQ-FIX-004 拉黑 400：服务端 `ImFriendController.blockFriend` 用
/// `@RequestParam String friendId, @RequestParam Boolean blackFlag` 接收
/// query 参数，客户端必须 query 传参、不得放 body（body 会被 Spring
/// 忽略并返回 400）。本组用例把该契约钉死在请求层。
void main() {
  group('buildBlockFriendUrl（纯函数）', () {
    test('拉黑 true：URL 精确匹配，friendId/blackFlag 均为 query 参数', () {
      expect(
        buildBlockFriendUrl('f1001', true),
        '/im-business/api/friend/block?friendId=f1001&blackFlag=true',
      );
    });

    test('取消拉黑 false：blackFlag=false', () {
      expect(
        buildBlockFriendUrl('f1001', false),
        '/im-business/api/friend/block?friendId=f1001&blackFlag=false',
      );
    });

    test('query 结构正确：path 为 /friend/block，仅含 friendId/blackFlag 两参数', () {
      final url = buildBlockFriendUrl('f-1_2', true);
      final uri = Uri.parse('http://t$url');
      expect(uri.path, '/im-business/api/friend/block');
      expect(uri.queryParameters['friendId'], 'f-1_2');
      expect(uri.queryParameters['blackFlag'], 'true');
      expect(uri.queryParameters.keys.toList(), ['friendId', 'blackFlag']);
    });
  });

  group('blockFriend 请求语义（REQ-FIX-004 拉黑 400）', () {
    test('friendId/blackFlag 必须走 query，不得放 body', () async {
      RequestOptions? captured;
      final capture = InterceptorsWrapper(
        onRequest: (options, handler) {
          captured = options;
          handler.reject(
            DioException(requestOptions: options, type: DioExceptionType.cancel),
          );
        },
      );
      DioClient.dio.interceptors.insert(0, capture);
      addTearDown(() => DioClient.dio.interceptors.remove(capture));

      await FriendService().blockFriend('u1', 'f1001', true);

      expect(captured, isNotNull);
      expect(captured!.method, 'POST');
      expect(captured!.uri.path, endsWith('/friend/block'));
      expect(
        captured!.uri.queryParameters['friendId'],
        'f1001',
        reason: 'friendId 必须为 query 参数（服务端 @RequestParam）',
      );
      expect(
        captured!.uri.queryParameters['blackFlag'],
        'true',
        reason: 'blackFlag 必须为 query 参数且为 true/false 字符串',
      );
      expect(
        captured!.data,
        isNull,
        reason: '不允许 body 传参（body 会被 Spring 忽略并返回 400）',
      );
    });
  });
}
