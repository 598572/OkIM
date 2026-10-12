import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/search/global_search_logic.dart';

/// PP-087：搜索结果与关键词错配。
///
/// `search()` 先置新词、清空旧结果，再 `await _doSearch()`；而 `_doSearch` 开头是
/// `if (isSearching.value) return;`——这条守卫本是为 **loadMore 重入** 与
/// **重复搜索去重**而设，但搜索框是「边输边搜」，用户在慢请求返回前换个词再搜时：
/// 新请求被整个吞掉（一次都不发），旧词的响应却在之后照常
/// `searchGroups.assignAll(...)` → **输入框是新词、列表是旧词的结果、高亮全失配**。
///
/// 与 PP-084（附近的人切档）、CH7W-054（朋友圈下拉刷新）同族，用同一个世代号范式。
Map<String, dynamic> _page(List<String> contents) => {
  'total': contents.length,
  'hasMore': false,
  'messages': [
    for (final c in contents)
      {
        'msgId': 'm-$c',
        'msgContent': c,
        'fromUserId': 'u1',
        'toUserId': 'u2',
        'chatId': 'c2c-u1-u2',
        'msgFormat': 1,
        'msgCreateTime': 1724388000000,
        'msgStatus': 2,
      },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PP-087 全局搜索：关键词切换与在途请求', () {
    test('旧词请求在途时搜新词 → 新词必须真的发请求，旧词结果不得落盘', () async {
      final calls = <String>[];
      final gates = <String, Completer<Map<String, dynamic>?>>{};
      final logic = GlobalSearchLogic(
        searchMessages:
            ({required String keyword, required int page, required int size}) {
              calls.add(keyword);
              return (gates[keyword] ??= Completer<Map<String, dynamic>?>())
                  .future;
            },
      );

      final first = logic.search('abc'); // 旧词在途
      final second = logic.search('abcd'); // 用户改词再搜（同样在途，不能 await）

      expect(
        calls,
        contains('abcd'),
        reason: 'PP-087：新词必须真的发出请求——原先被 isSearching 守卫吞掉，一次都不发',
      );

      gates['abc']!.complete(_page(['旧词结果'])); // 旧词姗姗来迟
      await first;

      List<String> contents() => [
        for (final g in logic.searchGroups)
          for (final m in g.messages) m.content,
      ];
      expect(
        contents(),
        isNot(contains('旧词结果')),
        reason: 'PP-087：旧词响应不得写进列表（输入框已是新词，列表却是旧词结果）',
      );
      expect(logic.keyword.value, 'abcd');

      gates['abcd']!.complete(_page(['新词结果']));
      await second;
      expect(contents(), ['新词结果'], reason: '新词结果应正常落盘');
    });

    test('同关键词重复触发仍被去重（守卫不得回退）', () async {
      var calls = 0;
      final gate = Completer<Map<String, dynamic>?>();
      final logic = GlobalSearchLogic(
        searchMessages:
            ({required String keyword, required int page, required int size}) {
              calls++;
              return gate.future;
            },
      );

      final a = logic.search('abc');
      final b = logic.search('abc'); // 重入
      gate.complete(_page(['r']));
      await Future.wait([a, b]);

      expect(
        calls,
        1,
        reason: '同关键词的在途重入仍应只发一次请求——作废只针对「换了词」，不能把去重也一并取消',
      );
    });
  });
}
