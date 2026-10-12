import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/widgets/emoji/emoji_data.dart';
import 'package:xzll_im_flutter_client/screens/mine/stickers/sticker_codes.dart';

/// NP-04：🫡 等在 Android 11（字形库止于 Emoji 13.0）渲染为空白方块。
///
/// 真机实锤（device/68、device/13）：表情面板与管理页的「收到」(🫡) 均不可见。
/// Unicode 基线：Android 11 = Emoji 13.0，🫡🫥🫰🫵🫶 都是 Emoji 14.0（Android 12L+）
/// ——凡 E14 字形全部剔除/替换，保证表情在目标机型全量可渲染。
/// 旧消息里已发出的 `[stk:🫡]` 大表情正文无法客户端修复（系统字体缺失），
/// 属历史数据，不在本项范围。
void main() {
  const e14 = ['🫡', '🫥', '🫰', '🫵', '🫶'];

  group('NP-04 Emoji-14 字形清查', () {
    test('表情面板全部分类不含 E14 字形', () {
      final all = [
        ...EmojiData.people,
        ...EmojiData.gestures,
        ...EmojiData.hearts,
        ...EmojiData.animals,
        ...EmojiData.food,
        ...EmojiData.activities,
        ...EmojiData.objects,
        ...EmojiData.travel,
      ];
      for (final e in e14) {
        expect(
          all,
          isNot(contains(e)),
          reason: 'NP-04：$e 是 Emoji 14.0 字形，Android 11 渲染为空白方块，必须剔除',
        );
      }
    });

    test('表情商店「收到」不再使用 E14 字形，且 12 项数量不变', () {
      final shoudao = stickerByName('收到');
      expect(shoudao, isNotNull);
      expect(
        e14,
        isNot(contains(shoudao!.emoji)),
        reason: 'NP-04：大表情「收到」换用 Android 11 可渲染的等价 emoji（原 🫡 空白）',
      );
      expect(kStickers, hasLength(12), reason: '照稿 STK 固定 12 项，只换字形不删项');
    });

    test('全部贴纸 emoji 均为非 E14 字形', () {
      for (final s in kStickers) {
        expect(e14, isNot(contains(s.emoji)), reason: '贴纸「${s.name}」需在 Android 11 可渲染');
      }
    });
  });
}
