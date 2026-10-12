import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_view.dart';

/// NP-05：群广场九宫格头像兜底填「?」。
///
/// `_char(index)` 原实现 `groupName.length > index ? substring : '?'`——
/// 「脱」（1 字）三个格全是「?」；「我偶」（2 字）第三格是「?」。
/// 群名不足三字时用**末字重复**补位，空名用「群」字兜底，
/// 全程不出现无意义的「?」方块。
void main() {
  group('NP-05 plazaGridChars（纯函数）', () {
    test('三字及以上 → 取前三字', () {
      expect(plazaGridChars('监控室'), ['监', '控', '室']);
      expect(plazaGridChars('监控室聊天'), ['监', '控', '室']);
    });

    test('两字群名 → 末字重复补第三格', () {
      expect(plazaGridChars('我偶'), ['我', '偶', '偶']);
    });

    test('一字群名 → 三格同一字（不再是三个「?」）', () {
      expect(plazaGridChars('脱'), ['脱', '脱', '脱']);
    });

    test('空群名 → 「群」字兜底（不出现「?」）', () {
      expect(plazaGridChars(''), ['群', '群', '群']);
    });
  });
}
