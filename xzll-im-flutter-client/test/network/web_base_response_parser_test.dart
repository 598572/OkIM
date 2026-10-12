import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/network/web_base_response_parser.dart';

/// 统一成功判定（REQ-FIX-006/007）：服务端 WebBaseResponse 结构
/// {"code": 1, "msg": "...", "data": ...}，code==1 才是成功。
/// 本组用例钉死：code 判定、非 Map 兜底、msg 双字段兼容与类型兜底。
void main() {
  group('parseWebBaseResponse 成功判定（REQ-FIX-006）', () {
    test('code==1 → ok=true 且返回 data', () {
      final r = parseWebBaseResponse({
        'code': 1,
        'msg': '响应成功',
        'data': {'users': ['u1']},
      });
      expect(r.ok, isTrue);
      expect(r.data, {'users': ['u1']});
      expect(r.msg, isNull);
    });

    test('code==1 且 data 为 null → ok=true，data=null', () {
      final r = parseWebBaseResponse({'code': 1, 'data': null});
      expect(r.ok, isTrue);
      expect(r.data, isNull);
    });

    test('code==-200 业务失败 → ok=false，msg 取服务端 msg', () {
      final r = parseWebBaseResponse({'code': -200, 'msg': '参数错误'});
      expect(r.ok, isFalse);
      expect(r.msg, '参数错误');
      expect(r.data, isNull);
    });

    test('code==-13 token 失效 → ok=false（与业务失败区分）', () {
      final r = parseWebBaseResponse({'code': -13, 'msg': '无效token'});
      expect(r.ok, isFalse);
      expect(r.msg, '无效token');
    });

    test('code 缺失（Spring 400 默认错误体）→ ok=false', () {
      final r = parseWebBaseResponse({
        'timestamp': '2026-08-20',
        'status': 400,
        'error': 'Bad Request',
      });
      expect(r.ok, isFalse);
      expect(r.msg, '请求失败');
    });
  });

  group('parseWebBaseResponse 非 Map 兜底（REQ-FIX-007）', () {
    test('null → ok=false，msg=响应数据异常', () {
      final r = parseWebBaseResponse(null);
      expect(r.ok, isFalse);
      expect(r.msg, '响应数据异常');
    });

    test('字符串 body → ok=false，msg=响应数据异常', () {
      final r = parseWebBaseResponse('ok');
      expect(r.ok, isFalse);
      expect(r.msg, '响应数据异常');
    });

    test('List body → ok=false，msg=响应数据异常', () {
      final r = parseWebBaseResponse([1, 2, 3]);
      expect(r.ok, isFalse);
      expect(r.msg, '响应数据异常');
    });
  });

  group('parseWebBaseResponse msg 字段兼容（REQ-FIX-007）', () {
    test('只有旧格式 message 字段 → msg 兼容读取', () {
      final r = parseWebBaseResponse({'code': -23, 'message': '老格式提示'});
      expect(r.msg, '老格式提示');
    });

    test('msg 与 message 并存 → msg 优先', () {
      final r = parseWebBaseResponse({
        'code': -200,
        'msg': '新字段',
        'message': '旧字段',
      });
      expect(r.msg, '新字段');
    });

    test('msg 非字符串 → 兜底默认文案，不抛类型异常', () {
      final r = parseWebBaseResponse({'code': -200, 'msg': 12345});
      expect(r.msg, '请求失败');
    });

    test('msg 为空字符串 → 兜底默认文案', () {
      final r = parseWebBaseResponse({'code': -200, 'msg': ''});
      expect(r.msg, '请求失败');
    });
  });
}
