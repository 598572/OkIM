import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/read_count_text.dart';

/// feat-group-read-count：群已读人数气泡文案（纯函数）。
/// 契约：第二参 [memberCount] = 「除发送者外的成员数」（分母），
/// 服务端 readCount 已排除发送者，故调用方需传 memberCount-1。
void main() {
  group('groupReadCountText', () {
    test('正常 N/M 格式（分母为除发送者外的成员数）', () {
      expect(groupReadCountText(3, 8), '3/8 已读');
    });

    test('N 取 min 防漂移（已读人数不应超过成员数）', () {
      expect(groupReadCountText(10, 8), '8/8 已读');
    });

    test('memberCount 为 0 时只显示 N', () {
      expect(groupReadCountText(3, 0), '3 已读');
    });

    test('全员已读', () {
      expect(groupReadCountText(8, 8), '8/8 已读');
    });

    test('无人已读', () {
      expect(groupReadCountText(0, 8), '0/8 已读');
    });

    test('回归本 bug：3 人群 A 发消息、B/C 已读 → 2/2 已读', () {
      expect(groupReadCountText(2, 2), '2/2 已读');
    });

    test('回归：分母为 0（memberCount=null 或单人群退化）时兜底只显示 N', () {
      expect(groupReadCountText(0, 0), '0 已读');
      expect(groupReadCountText(3, 0), '3 已读');
    });

    test('回归：N 取 min 在排除发送者后的分母上仍生效', () {
      // 水位线漂移：已读人数比分母还大时钳制为分母
      expect(groupReadCountText(10, 2), '2/2 已读');
    });
  });
}
