import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/utils/call_notification_id.dart';

void main() {
  group('notificationIdFromCallId（任务7：来电通知 id 溢出修复）', () {
    test('结果恒为合法 32 位非负 int（Android 通知 id 约束）', () {
      // 覆盖 64 位大 sessionId（runId feat-call-group-01 实测溢出的量级）
      final inputs = [
        '0',
        '1',
        '42',
        '2147483647', // 2^31-1
        '2147483648', // 2^31 恰好溢出
        '9223372036854775807', // int64 上限
        '1876543210987654321',
      ];
      for (final id in inputs) {
        final notificationId = notificationIdFromCallId(id);
        expect(notificationId, isNonNegative);
        expect(notificationId, lessThan(2147483648));
      }
    });

    test('同一 callId 恒等映射（弹出与取消必须同 id）', () {
      for (final id in ['123', '9223372036854775807', '98765432101234567']) {
        expect(notificationIdFromCallId(id), notificationIdFromCallId(id));
      }
    });

    test('不同 callId 映射尽量不同（抽样无碰撞）', () {
      final ids = [
        '1000000001', '1000000002', '1000000003', '1000000004',
        '1000000005', '1000000006', '1000000007', '1000000008',
        '1876543210987654321', '2876543210987654321',
      ];
      final mapped = ids.map(notificationIdFromCallId).toSet();
      expect(mapped.length, ids.length);
    });
  });
}
