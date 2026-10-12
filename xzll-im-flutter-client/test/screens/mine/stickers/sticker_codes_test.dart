import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/mine/stickers/sticker_codes.dart';

/// 表情商店数据与 `[stk:emoji]` 消息约定（照稿 s-stickers STK 12 项）
void main() {
  test('12 个表情照稿', () {
    expect(kStickers.length, 12);
    expect(kStickers.first.emoji, '😺');
    expect(kStickers.first.name, '猫猫点头');
    expect(kStickers.last.name, '收到');
  });

  group('buildStickerMessage / parseStickerMessage', () {
    test('构造与解析互逆', () {
      final msg = buildStickerMessage('🙏');
      expect(msg, '[stk:🙏]');
      expect(parseStickerMessage(msg), '🙏');
    });

    test('普通文本/表情混排不误判', () {
      expect(parseStickerMessage('你好'), isNull);
      expect(parseStickerMessage('[stk:🙏] 你好'), isNull);
      expect(parseStickerMessage(''), isNull);
    });

    test('前后空白容忍', () {
      expect(parseStickerMessage('  [stk:🐸]  '), '🐸');
    });
  });

  test('stickerByName 命中与未命中', () {
    expect(stickerByName('吃瓜')?.emoji, '🍿');
    expect(stickerByName('不存在'), isNull);
  });
}
