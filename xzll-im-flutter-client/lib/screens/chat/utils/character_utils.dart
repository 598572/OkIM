import 'package:characters/characters.dart';

/// 按用户感知字符（grapheme）安全截断：emoji/组合字符不会被切半，超长补省略号。
///
/// CH7W-018：此前 `substring(0, n)` 在 emoji 边界会截出半个字符（替换符 �）。
String truncateChars(String text, int maxLength) {
  if (text.isEmpty || maxLength <= 0) return '';
  final chars = text.characters;
  if (chars.length <= maxLength) return text;
  return '${chars.take(maxLength)}...';
}

/// 删除最后一个用户感知字符：表情退格一次删一个完整 emoji。
///
/// CH7W-019：此前 `substring(0, length - 1)` 会把 emoji（2 个 code unit）切成半个。
String deleteLastChar(String text) {
  if (text.isEmpty) return '';
  final chars = text.characters;
  return chars.take(chars.length - 1).toString();
}

/// 安全取显示名首字符（按用户感知字符）：emoji/组合字符不会被切半，空/null 返回 fallback。
///
/// CH7W-048：此前 `name[0]` / `substring(0, 1)` 在 emoji 昵称上会截出半个字符（替换符 �），
/// 全库头像兜底/通讯录分组统一走此函数。
String firstChar(String? text, {String fallback = '?'}) {
  if (text == null || text.isEmpty) return fallback;
  return text.characters.first;
}
