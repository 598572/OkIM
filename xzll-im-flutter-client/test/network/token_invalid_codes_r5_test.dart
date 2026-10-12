import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/network/token_invalid.dart';

/// 构造带字符串响应体的 DioException（isDioTokenInvalid 的 plain 路径）。
DioException _dioErrWithBody(String body) {
  final options = RequestOptions(path: '/x');
  return DioException(
    requestOptions: options,
    response: Response<dynamic>(requestOptions: options, data: body),
  );
}

/// PP-056 缺口补钉：会话被踢返回的是 -23 而非 -13（2026-09-20 实测）。
///
/// 实测链路：同端二次登录 → 服务端删除旧会话条目 → 旧 token 请求
/// `GET /im-social/social/greeting/received` → 网关返回
/// `{"code":-23,"msg":"权限不足，无法访问接口 [GET] ..."}`（HTTP 200）。
/// 拦截器此前只认 -13，导致被踢会话既不刷新也不引导重登，
/// 页面把鉴权失败渲染成空态（如招呼页「还没有收到招呼」）。
void main() {
  group('isTokenInvalidResponse（-13 与 -23 双码识别）', () {
    test('-13（TOKEN_INVALID）判定为失效', () {
      expect(
        isTokenInvalidResponse({'code': -13, 'msg': 'Not Authenticated'}),
        isTrue,
      );
    });

    test('-23（会话被踢/权限不足）判定为失效 —— 本次修复的核心用例', () {
      expect(
        isTokenInvalidResponse({
          'code': -23,
          'msg': '权限不足，无法访问接口 [GET] /im-social/social/greeting/received',
        }),
        isTrue,
      );
    });

    test('-200（默认业务失败）不判定为失效', () {
      expect(isTokenInvalidResponse({'code': -200, 'msg': '用户ID不能为空'}),
          isFalse);
    });

    test('正常业务响应（code=1）不判定为失效', () {
      expect(isTokenInvalidResponse({'code': 1, 'data': []}), isFalse);
    });

    test('非 Map 响应体不判定为失效', () {
      expect(isTokenInvalidResponse('{"code":-23}'), isFalse);
      expect(isTokenInvalidResponse(null), isFalse);
    });
  });

  group('isDioTokenInvalid（字符串体两码都要认）', () {
    test('字符串体 -23 判定为失效', () {
      expect(isDioTokenInvalid(_dioErrWithBody('{"code":-23,"msg":"权限不足"}')),
          isTrue);
    });

    test('字符串体 -13 判定为失效', () {
      expect(
          isDioTokenInvalid(
              _dioErrWithBody('{"code":-13,"msg":"Not Authenticated"}')),
          isTrue);
    });
  });
}
