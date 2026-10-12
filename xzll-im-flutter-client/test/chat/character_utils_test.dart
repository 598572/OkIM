import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/character_utils.dart';

/// CH7W-018 / CH7W-019：emoji 安全的字符工具。
/// - truncateChars：按用户感知字符（grapheme）截断，emoji/组合字符不会被切半；
/// - deleteLastChar：表情退格一次删一个完整 emoji；
/// - firstChar：安全取显示名首字符（CH7W-048）。
void main() {
  group('truncateChars', () {
    test('emoji 边界截断不产生半个字符', () {
      expect(truncateChars('😀😀😀😀😀', 3), '😀😀😀...');
    });

    test('短于上限原样返回', () {
      expect(truncateChars('早上好', 10), '早上好');
    });

    test('恰好等于上限原样返回', () {
      expect(truncateChars('abcde', 5), 'abcde');
    });

    test('混合 emoji+中文按字符数截断', () {
      expect(truncateChars('你好😀世界！', 3), '你好😀...');
    });

    test('空串返回空', () {
      expect(truncateChars('', 40), '');
    });

    test('上限为 0 返回空', () {
      expect(truncateChars('abc', 0), '');
    });
  });

  group('deleteLastChar', () {
    test('退格一次删一个完整 emoji', () {
      expect(deleteLastChar('ab😀'), 'ab');
    });

    test('普通字符退格', () {
      expect(deleteLastChar('你好'), '你');
    });

    test('只剩一个 emoji 删空', () {
      expect(deleteLastChar('😀'), '');
    });

    test('空串原样返回', () {
      expect(deleteLastChar(''), '');
    });

    test('连续退格两个 emoji 全部删除', () {
      var text = '😀😀';
      text = deleteLastChar(text);
      text = deleteLastChar(text);
      expect(text, '');
    });
  });

  group('firstChar', () {
    test('emoji 昵称首字符不截半', () {
      expect(firstChar('😀快乐'), '😀');
    });

    test('组合 emoji 按 grapheme 完整取出', () {
      expect(firstChar('👨‍👩‍👧家庭'), '👨‍👩‍👧');
    });

    test('普通字符取首字符', () {
      expect(firstChar('张三'), '张');
      expect(firstChar('Alice'), 'A');
    });

    test('空串返回 fallback', () {
      expect(firstChar(''), '?');
    });

    test('null 返回 fallback', () {
      expect(firstChar(null), '?');
    });

    test('自定义 fallback', () {
      expect(firstChar('', fallback: '#'), '#');
    });
  });
}
