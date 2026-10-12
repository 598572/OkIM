import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/discover/nearby/nearby_controller.dart';

/// countUnhandled 纯函数单测（走查 6 轮逻辑漏修复：
/// 附近的人打招呼页无入口可达，新增 AppBar 红点显示未处理招呼数）
void main() {
  group('countUnhandled：统计收到的未处理（status==0）招呼数', () {
    test('null → 0', () {
      expect(NearbyController.countUnhandled(null), 0);
    });

    test('空列表 → 0', () {
      expect(NearbyController.countUnhandled([]), 0);
    });

    test('全部已处理（status=1/2）→ 0', () {
      expect(
        NearbyController.countUnhandled([
          {'status': 1, 'id': 'a'},
          {'status': 2, 'id': 'b'},
        ]),
        0,
      );
    });

    test('混合：3 条中 2 条未处理 → 2', () {
      expect(
        NearbyController.countUnhandled([
          {'status': 0, 'id': 'a'},
          {'status': 1, 'id': 'b'},
          {'status': 0, 'id': 'c'},
        ]),
        2,
      );
    });

    test('status 缺失按 0 处理（服务端字段缺省）', () {
      expect(
        NearbyController.countUnhandled([
          {'id': 'a'},
          {'status': 1, 'id': 'b'},
        ]),
        1,
      );
    });

    test('非 Map 元素忽略不崩', () {
      expect(
        NearbyController.countUnhandled(['x', null, {'status': 0}]),
        1,
      );
    });
  });
}
