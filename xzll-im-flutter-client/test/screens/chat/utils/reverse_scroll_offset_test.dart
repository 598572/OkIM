import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/reverse_scroll_offset.dart';

void main() {
  group('estimateReverseOffset', () {
    test('index 0（最新消息）在 reverse 列表位于底部，偏移为 maxScrollExtent', () {
      expect(estimateReverseOffset(index: 0, maxScrollExtent: 800), 800);
    });

    test('越靠上的历史消息偏移越小（从底部反向减）', () {
      expect(estimateReverseOffset(index: 1, maxScrollExtent: 800), 720);
      expect(estimateReverseOffset(index: 10, maxScrollExtent: 800), 0);
    });

    test('负 index 兜底为 0', () {
      expect(estimateReverseOffset(index: -1, maxScrollExtent: 800), 0);
    });

    test('估算超过范围时 clamp 到 [0, maxScrollExtent]', () {
      expect(estimateReverseOffset(index: 100, maxScrollExtent: 800), 0);
      expect(estimateReverseOffset(index: 0, maxScrollExtent: 800), 800);
    });

    test('自定义 itemHeight 生效', () {
      expect(
        estimateReverseOffset(
          index: 3,
          maxScrollExtent: 600,
          itemHeight: 120,
        ),
        240,
      );
    });
  });
}
