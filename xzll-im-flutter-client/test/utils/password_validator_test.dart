import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/utils/password_validator.dart';

/// 密码/手机号校验纯函数单测（ch7 账号管理：改密/忘记密码共用）
void main() {
  group('validatePassword', () {
    test('空密码报错', () {
      expect(validatePassword(''), '请输入密码');
      expect(validatePassword(null), '请输入密码');
      expect(validatePassword('  '), '请输入密码');
    });

    test('过短报错', () {
      expect(validatePassword('ab12'), '密码至少 8 位');
    });

    test('纯数字/纯字母报错', () {
      expect(validatePassword('12345678'), '密码需包含字母和数字');
      expect(validatePassword('abcdefgh'), '密码需包含字母和数字');
    });

    test('合法密码通过（含边界8位）', () {
      expect(validatePassword('abcd1234'), isNull);
      expect(validatePassword(' Abcd1234 '), isNull); // trim 后合法
    });
  });

  group('validatePasswordConfirm', () {
    test('确认密码为空报错', () {
      expect(validatePasswordConfirm('abcd1234', ''), '请再次输入密码');
      expect(validatePasswordConfirm('abcd1234', null), '请再次输入密码');
    });

    test('两次不一致报错', () {
      expect(validatePasswordConfirm('abcd1234', 'abcd1235'), '两次输入的密码不一致');
    });

    test('一致通过', () {
      expect(validatePasswordConfirm('abcd1234', 'abcd1234'), isNull);
    });

    test('新密码 trim 后一致也通过', () {
      expect(validatePasswordConfirm(' abcd1234 ', 'abcd1234'), isNull);
    });
  });

  group('validatePhone', () {
    test('空手机号报错', () {
      expect(validatePhone(''), '请输入手机号');
      expect(validatePhone(null), '请输入手机号');
    });

    test('非法格式报错', () {
      expect(validatePhone('12345678901'), '请输入有效的手机号'); // 第二位非法
      expect(validatePhone('1380013800'), '请输入有效的手机号'); // 10位
      expect(validatePhone('138001380012'), '请输入有效的手机号'); // 12位
      expect(validatePhone('abc'), '请输入有效的手机号');
    });

    test('合法手机号通过', () {
      expect(validatePhone('13800138000'), isNull);
      expect(validatePhone(' 19912345678 '), isNull); // trim 后合法
    });
  });
}
