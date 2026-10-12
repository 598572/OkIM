/// 表情商店数据与消息约定（照稿 s-stickers STK 12 项 + renderStk）。
///
/// 大表情走文本消息通道，约定 `[stk:emoji]`；
/// 构造/解析为纯函数，供单测覆盖。
library;

/// 表情商店 12 项（照稿 STK：大 emoji + 名称）
const List<({String emoji, String name})> kStickers = [
  (emoji: '😺', name: '猫猫点头'),
  (emoji: '🙈', name: '捂眼'),
  (emoji: '🉑', name: '可'),
  (emoji: '🙏', name: '谢谢老板'),
  (emoji: '🤡', name: '小丑'),
  (emoji: '😭', name: '大哭'),
  (emoji: '🧠', name: '上头'),
  (emoji: '🪴', name: '绿植'),
  (emoji: '🐸', name: '蛙'),
  (emoji: '🤝', name: '握手'),
  (emoji: '🍿', name: '吃瓜'),
  // NP-04：🫡 是 Emoji 14.0 字形（Android 11 渲染空白方块），换等价的 🙇
  (emoji: '🙇', name: '收到'),
];

/// 构造大表情文本消息（约定 `[stk:emoji]`）
String buildStickerMessage(String emoji) => '[stk:$emoji]';

/// 解析文本是否为大表情消息；是则返回 emoji，否则 null
String? parseStickerMessage(String content) {
  final m = RegExp(r'^\[stk:(.+)\]$').firstMatch(content.trim());
  return m?.group(1);
}

/// 按名称查表情项（找不到返回 null）
({String emoji, String name})? stickerByName(String name) {
  for (final s in kStickers) {
    if (s.name == name) return s;
  }
  return null;
}
