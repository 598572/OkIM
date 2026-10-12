import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';

/// REQ-FIX-007：ApiResponse.fromJson 读 json['message']，服务端字段是 msg，
/// 导致 validate/refresh token 两条链路错误提示恒丢。
/// 本组用例钉死 msg 双字段兼容 + 非字符串类型兜底。
void main() {
  group('ApiResponse.fromJson msg 字段', () {
    test('服务端 msg 字段 → message 正确读取', () {
      final r = ApiResponse<int>.fromJson({'code': -200, 'msg': '验证码错误'});
      expect(r.message, '验证码错误');
    });

    test('旧格式 message 字段 → 兼容读取', () {
      final r = ApiResponse<int>.fromJson({'code': -13, 'message': '无效token'});
      expect(r.message, '无效token');
    });

    test('msg 与 message 并存 → msg 优先', () {
      final r = ApiResponse<int>.fromJson({
        'code': 1,
        'msg': '新字段',
        'message': '旧字段',
      });
      expect(r.message, '新字段');
    });

    test('msg 非字符串 → 兜底 null，不抛类型转换异常', () {
      final r = ApiResponse<int>.fromJson({'code': -200, 'msg': 42});
      expect(r.message, isNull);
    });

    test('无 msg/message → null', () {
      final r = ApiResponse<int>.fromJson({'code': 1, 'data': 5});
      expect(r.message, isNull);
    });

    test('data 与 fromJsonT → 正常解析', () {
      final r = ApiResponse<int>.fromJson(
        {'code': 1, 'msg': '响应成功', 'data': {'value': 7}},
        fromJsonT: (d) => d['value'] as int,
      );
      expect(r.success, isTrue);
      expect(r.data, 7);
    });
  });
}
