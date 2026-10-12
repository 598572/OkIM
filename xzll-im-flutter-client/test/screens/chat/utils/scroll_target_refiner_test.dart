import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/scroll_target_refiner.dart';

void main() {
  group('refineTargetOffset', () {
    test('两点线性拟合外推：图片会话行高 300px 也能逼近真实位置', () {
      // 视觉序 10→3000px、12→3600px（300px/条），目标视觉序 40
      final offset = refineTargetOffset(
        targetVisualIndex: 40,
        measuredOffsets: {10: 3000.0, 12: 3600.0},
        maxScrollExtent: 20000,
        fallbackItemHeight: 80,
      );
      // 拟合 slope=300，基准(12,3600) 外推 40：3600+28*300=12000
      expect(offset, 12000);
    });

    test('外推结果 clamp 到 maxScrollExtent', () {
      final offset = refineTargetOffset(
        targetVisualIndex: 40,
        measuredOffsets: {10: 3000.0, 12: 3600.0},
        maxScrollExtent: 5000,
        fallbackItemHeight: 80,
      );
      expect(offset, 5000);
    });

    test('单点退化为平均行高外推', () {
      final offset = refineTargetOffset(
        targetVisualIndex: 20,
        measuredOffsets: {10: 2500.0},
        maxScrollExtent: 20000,
        fallbackItemHeight: 80,
      );
      expect(offset, 5000); // 250/条 × 20
    });

    test('无测量点兜底滚到顶（老消息方向）', () {
      expect(
        refineTargetOffset(
          targetVisualIndex: 30,
          measuredOffsets: {},
          maxScrollExtent: 4000,
          fallbackItemHeight: 80,
        ),
        4000,
      );
    });

    test('目标在测量点之间（向底部内插）不越界', () {
      final offset = refineTargetOffset(
        targetVisualIndex: 11,
        measuredOffsets: {10: 3000.0, 12: 3600.0},
        maxScrollExtent: 20000,
        fallbackItemHeight: 80,
      );
      expect(offset, 3300);
    });
  });
}
