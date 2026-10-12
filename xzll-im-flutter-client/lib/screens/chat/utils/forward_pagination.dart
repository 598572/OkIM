/// 转发目标列表分页拉取的纯逻辑（CH7W-002）。
///
/// 此前转发选择器一次只拉 `pageSize:100`，会话/好友超过 100 时
/// 目标在列表里找不到。修复：满页则继续拉下一页直至缺页，
/// 累加时按业务 id 去重，避免接口翻页边界重复。
library;

/// 判断是否还有下一页：返回条数等于满页大小 → 继续；缺页/空 → 结束。
bool forwardListHasNextPage(List<dynamic> pageItems, int pageSize) {
  if (pageSize <= 0) return false;
  return pageItems.length >= pageSize;
}

/// 把新页数据累加进累积列表，按 [keyOf] 去重（保留先到的）。
void accumulateForwardPage<T>({
  required List<T> accumulated,
  required Iterable<T> pageItems,
  required String Function(T) keyOf,
  required void Function(Iterable<T>) append,
}) {
  final seen = accumulated.map(keyOf).toSet();
  final fresh = <T>[];
  for (final item in pageItems) {
    final k = keyOf(item);
    if (seen.contains(k)) continue;
    seen.add(k);
    fresh.add(item);
  }
  append(fresh);
}
