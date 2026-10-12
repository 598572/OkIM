import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/utils/qr_payload.dart';

void main() {
  group('buildUserQrPayload', () {
    test('拼接 xzllim://user/{userId} 协议串', () {
      expect(buildUserQrPayload('u123456'), 'xzllim://user/u123456');
    });
  });

  group('parseQrPayload', () {
    test('解析合法用户协议串', () {
      expect(parseQrPayload('xzllim://user/u123456'), 'u123456');
    });

    test('容忍首尾空白', () {
      expect(parseQrPayload('  xzllim://user/abc  \n'), 'abc');
    });

    test('非本协议内容返回 null', () {
      expect(parseQrPayload('https://example.com/user/u1'), isNull);
      expect(parseQrPayload('普通文本'), isNull);
      expect(parseQrPayload(''), isNull);
    });

    test('协议前缀相似但不匹配返回 null', () {
      expect(parseQrPayload('xzllim://user/'), isNull);
      expect(parseQrPayload('xzllim://group/g1'), isNull);
      expect(parseQrPayload('http://xzllim://user/u1'), isNull);
    });

    test('往返一致', () {
      final payload = buildUserQrPayload('user_01-xyZ');
      expect(parseQrPayload(payload), 'user_01-xyZ');
    });
  });
}
