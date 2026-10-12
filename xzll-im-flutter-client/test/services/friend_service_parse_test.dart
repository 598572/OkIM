import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/request/user_search_request.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/services/friend_service.dart';

/// REQ-FIX-007 null 兜底：Dio 栈 service 的 inline 判定块
/// `data is Map && data['code']==1`，data 非 Map 时 `data['msg']` 曾抛
/// NoSuchMethodError 被 catch 吞成「网络异常」。
/// 统一 parser 后：非 Map → 结构化错误「响应数据异常」；
/// 业务失败 → 错误信息取服务端 msg；code==1 → 成功。
void main() {
  /// 用请求拦截器直接 resolve 一个伪造响应，绕开真实网络。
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

  group('friend_service 响应兜底（REQ-FIX-007）', () {
    test('data 非 Map（List）→ 返回「响应数据异常」而非「网络异常」', () async {
      await installInterceptor(resolveWith(<dynamic>[]));

      final result = await FriendService().searchUsers(
        UserSearchRequest(keyword: 'k', currentUserId: 'u1'),
      );
      expect(result.success, isFalse);
      expect(result.message, '响应数据异常');
    });

    test('data 非 Map（空字符串）→ 返回「响应数据异常」', () async {
      await installInterceptor(resolveWith(''));

      final result = await FriendService().searchUsers(
        UserSearchRequest(keyword: 'k', currentUserId: 'u1'),
      );
      expect(result.success, isFalse);
      expect(result.message, '响应数据异常');
    });

    test('code==-200 业务失败 → 错误信息取服务端 msg', () async {
      await installInterceptor(
        resolveWith({'code': -200, 'msg': '用户不存在'}),
      );

      final result = await FriendService().searchUsers(
        UserSearchRequest(keyword: 'k', currentUserId: 'u1'),
      );
      expect(result.success, isFalse);
      expect(result.message, '用户不存在');
    });

    test('code==1 且 data 为 List → 成功并解析列表', () async {
      await installInterceptor(
        resolveWith({
          'code': 1,
          'msg': '响应成功',
          'data': [
            {'userId': '1', 'userName': '张三', 'friendStatus': 0},
            {'userId': '2', 'userName': '李四', 'friendStatus': 1},
          ],
        }),
      );

      final result = await FriendService().searchUsers(
        UserSearchRequest(keyword: 'k', currentUserId: 'u1'),
      );
      expect(result.success, isTrue);
      expect(result.data, hasLength(2));
      expect(result.data![0].displayName, '张三');
    });

    test('deleteFriend code==-13 token 失效 → 错误信息取服务端 msg', () async {
      await installInterceptor(
        resolveWith({'code': -13, 'msg': '无效token'}),
      );

      final result = await FriendService().deleteFriend('u1', 'f1');
      expect(result.success, isFalse);
      expect(result.message, '无效token');
    });
  });
}
