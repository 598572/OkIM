import 'package:characters/characters.dart';
import 'package:lpinyin/lpinyin.dart';
import 'package:xzll_im_flutter_client/models/domain/friend.dart';

/// 通讯录纯逻辑：搜索过滤 + 首字母分组（照稿 renderContacts 的
/// `friends.filter(...)` 与 `f.l !== cur` 分组算法，抽出可单测）。

/// 按关键词过滤好友：匹配展示名（备注 > 全称 > 用户名）、好友名或好友 ID；
/// 空关键词返回全量副本。大小写不敏感。
List<Friend> filterFriends(List<Friend> friends, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return List.of(friends);
  return friends.where((f) {
    return f.displayName.toLowerCase().contains(q) ||
        (f.friendName ?? '').toLowerCase().contains(q) ||
        (f.remark ?? '').toLowerCase().contains(q) ||
        f.friendId.toLowerCase().contains(q);
  }).toList();
}

/// 按展示名首字母分组并排序：A-Z 在前按字母序，'中'（中文）其后，'#' 兜底最后。
/// 组内按展示名排序。返回有序 LinkedHashMap（Dart Map 本身保插入序）。
Map<String, List<Friend>> groupFriendsByLetter(List<Friend> friends) {
  final grouped = <String, List<Friend>>{};
  for (final friend in friends) {
    final letter = firstLetterOf(friend.displayName);
    grouped.putIfAbsent(letter, () => []).add(friend);
  }
  final sortedKeys = grouped.keys.toList()
    ..sort((a, b) {
      final ra = _rank(a), rb = _rank(b);
      if (ra != rb) return ra.compareTo(rb);
      return a.compareTo(b);
    });
  final sorted = <String, List<Friend>>{};
  for (final key in sortedKeys) {
    // CH7W-037：组内按拼音排序（张安 zhangan < 张三 zhangsan），非 Unicode 序
    grouped[key]!.sort((a, b) {
      final pa = PinyinHelper.getPinyinE(a.displayName, separator: '');
      final pb = PinyinHelper.getPinyinE(b.displayName, separator: '');
      return pa.compareTo(pb);
    });
    sorted[key] = grouped[key]!;
  }
  return sorted;
}

/// 分组排序权重：A-Z=0，中文=1，#兜底=2。
int _rank(String k) => k == '中' ? 1 : (k == '#' ? 2 : 0);

/// 展示名首字母：A-Z 原字母大写；中文按拼音首字母（CH7W-037：不再全挤
/// 「中」组，如 张→Z）；其余（emoji/数字等）归「#」。
/// CH7W-048：`name[0]` 会截断 emoji（半个字符），改用 grapheme 安全取首字符。
String firstLetterOf(String name) {
  if (name.isEmpty) return '#';
  final char = name.characters.first.toUpperCase();
  if (RegExp(r'[A-Z]').hasMatch(char)) return char;
  if (RegExp(r'[一-龥]').hasMatch(char)) {
    final pinyin = PinyinHelper.getPinyinE(char, separator: '');
    if (pinyin.isNotEmpty) return pinyin[0].toUpperCase();
    return '#';
  }
  return '#';
}
