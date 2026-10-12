/// 大表情（sticker）文本约定解析（纯函数，零依赖，单测覆盖）。
///
/// 照稿 docs/design/ch07-okim-prototype-final.html `.sticker`：
/// 本地约定文本消息内容形如 `[stk:😀]` 时，整条消息按大表情气泡渲染
/// （44px emoji、无气泡底色）。其余文本按普通文本气泡渲染。
class StickerParser {
  StickerParser._();

  static final RegExp _pattern = RegExp(r'^\[stk:(.+)\]$');

  /// 解析大表情内容。
  ///
  /// 返回 emoji 字符串（如 `😀`）；内容不是合法的 `[stk:...]` 约定
  /// （普通文本 / 空串 / 带前后空白的多段文本）时返回 null。
  /// `[stk:]`（空表情）视为非法，防止渲染出空气泡。
  static String? parse(String content) {
    final trimmed = content.trim();
    if (trimmed.isEmpty) return null;
    final match = _pattern.firstMatch(trimmed);
    if (match == null) return null;
    final emoji = match.group(1)!.trim();
    return emoji.isEmpty ? null : emoji;
  }
}
