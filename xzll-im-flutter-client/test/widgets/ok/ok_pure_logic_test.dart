import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_deliv_state.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_swipe_action.dart';

/// 纯逻辑函数单测：nextDelivState / swipeSnap
void main() {
  group('nextDelivState 正常流转', () {
    test('sending → sent → read 主链路', () {
      expect(nextDelivState(OkDelivStatus.sending, OkDelivEvent.sent),
          OkDelivStatus.sent);
      expect(nextDelivState(OkDelivStatus.sent, OkDelivEvent.read),
          OkDelivStatus.read);
    });

    test('sending → failed → retry(sending)', () {
      expect(nextDelivState(OkDelivStatus.sending, OkDelivEvent.fail),
          OkDelivStatus.failed);
      expect(nextDelivState(OkDelivStatus.failed, OkDelivEvent.retry),
          OkDelivStatus.sending);
    });
  });

  group('nextDelivState 幂等/非法分支', () {
    test('sending 上 read/retry 不动', () {
      expect(nextDelivState(OkDelivStatus.sending, OkDelivEvent.read),
          OkDelivStatus.sending);
      expect(nextDelivState(OkDelivStatus.sending, OkDelivEvent.retry),
          OkDelivStatus.sending);
    });

    test('sent 上 sent 幂等、fail 不回退（送达不撤销）', () {
      expect(nextDelivState(OkDelivStatus.sent, OkDelivEvent.sent),
          OkDelivStatus.sent);
      expect(nextDelivState(OkDelivStatus.sent, OkDelivEvent.fail),
          OkDelivStatus.sent);
    });

    test('read 是终态', () {
      for (final e in OkDelivEvent.values) {
        expect(nextDelivState(OkDelivStatus.read, e), OkDelivStatus.read);
      }
    });

    test('failed 上 sent/read 不复活为已送达', () {
      expect(nextDelivState(OkDelivStatus.failed, OkDelivEvent.sent),
          OkDelivStatus.failed);
      expect(nextDelivState(OkDelivStatus.failed, OkDelivEvent.read),
          OkDelivStatus.failed);
    });
  });

  group('swipeSnap 正常分支', () {
    test('滑过阈值吸附 -maxDrag', () {
      expect(swipeSnap(-45), -88);
      expect(swipeSnap(-88), -88);
      expect(swipeSnap(-500), -88); // 超拽 clamp
    });

    test('不足阈值弹回 0', () {
      expect(swipeSnap(0), 0);
      expect(swipeSnap(-44), 0);
      expect(swipeSnap(-43.9), 0);
      expect(swipeSnap(30), 0); // 右拖也归零
    });

    test('阈值边界恰好等于 -threshold 时吸附（稿 < -44 判断，-45 起吸附）', () {
      expect(swipeSnap(-44, threshold: 44), 0);
      expect(swipeSnap(-44.5, threshold: 44), -88);
    });
  });

  group('swipeSnap 边界/异常', () {
    test('自定义 maxDrag/threshold', () {
      expect(swipeSnap(-30, threshold: 20, maxDrag: 60), -60);
      expect(swipeSnap(-19, threshold: 20, maxDrag: 60), 0);
    });

    test('maxDrag<=0 恒 0（防御）', () {
      expect(swipeSnap(-100, maxDrag: 0), 0);
      expect(swipeSnap(-100, maxDrag: -10), 0);
    });
  });
}
