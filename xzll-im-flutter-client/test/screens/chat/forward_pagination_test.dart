import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/forward_pagination.dart';

/// CH7W-002：转发目标列表此前一次只拉 pageSize:100，会话/好友超过 100 时
/// 目标找不到。修复改为分页递归拉取，本测试钉住分页继续/终止判定。
void main() {
  group('forwardListHasNextPage（满页继续 / 缺页即停）', () {
    test('返回数等于 pageSize → 还有下一页', () {
      expect(forwardListHasNextPage(List.filled(100, 'x'), 100), isTrue);
    });

    test('返回数小于 pageSize → 已到最后一页', () {
      expect(forwardListHasNextPage(List.filled(37, 'x'), 100), isFalse);
      expect(forwardListHasNextPage(const [], 100), isFalse);
    });

    test('pageSize 为 0 时防御性返回 false（避免死循环）', () {
      expect(forwardListHasNextPage(const [1, 2], 0), isFalse);
    });
  });

  group('accumulateForwardPage（页数据累加去重）', () {
    test('同 id 条目不重复累加', () {
      final acc = <String>[];
      accumulateForwardPage<String>(
        accumulated: acc,
        pageItems: ['a', 'b'],
        keyOf: (x) => x,
        append: acc.addAll,
      );
      accumulateForwardPage<String>(
        accumulated: acc,
        pageItems: ['b', 'c'],
        keyOf: (x) => x,
        append: acc.addAll,
      );
      expect(acc, ['a', 'b', 'c']);
    });

    test('不同 id 全部累加，保持到达顺序', () {
      final acc = <String>[];
      accumulateForwardPage<String>(
        accumulated: acc,
        pageItems: ['x', 'y'],
        keyOf: (x) => x,
        append: acc.addAll,
      );
      expect(acc, ['x', 'y']);
    });
  });
}
