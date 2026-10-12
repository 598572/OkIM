import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/media_message_size.dart';

/// CH7W-040：图片/视频按原始宽高比等比缩放。
/// 最长边上限 240、短边下限 80；无宽高信息时兜底 200×200 方图
/// （与历史渲染一致）。
void main() {
  group('scaleForDisplay（纯函数）', () {
    test('横图 800×600 → 240×180（长边封顶 240）', () {
      expect(
        MediaMessageSize.scaleForDisplay(width: 800, height: 600),
        const Size(240, 180),
      );
    });

    test('竖图 600×800 → 180×240', () {
      expect(
        MediaMessageSize.scaleForDisplay(width: 600, height: 800),
        const Size(180, 240),
      );
    });

    test('方图 1000×1000 → 240×240', () {
      expect(
        MediaMessageSize.scaleForDisplay(width: 1000, height: 1000),
        const Size(240, 240),
      );
    });

    test('小图 50×30 → 短边补到 80（长边再复核不超 240）', () {
      final size = MediaMessageSize.scaleForDisplay(width: 50, height: 30);
      expect(size.height, 80);
      expect(size.width, lessThanOrEqualTo(240));
      expect(size.width / size.height, closeTo(50 / 30, 0.01));
    });

    test('无宽高信息 → 200×200 兜底', () {
      expect(MediaMessageSize.scaleForDisplay(), const Size(200, 200));
    });

    test('非法宽高（0/-1）→ 200×200 兜底', () {
      expect(
        MediaMessageSize.scaleForDisplay(width: 0, height: 0),
        const Size(200, 200),
      );
      expect(
        MediaMessageSize.scaleForDisplay(width: -1, height: 100),
        const Size(200, 200),
      );
    });
  });
}
