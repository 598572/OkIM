import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/utils/reconnect_state.dart';

void main() {
  group('resolveReconnecting（任务8.1：重连状态翻转纯逻辑）', () {
    test('初始 false：reconnecting 事件 → true', () {
      expect(
        resolveReconnecting(false, ReconnectEventKind.reconnecting),
        isTrue,
      );
    });

    test('重连中：reconnected 事件 → false', () {
      expect(
        resolveReconnecting(true, ReconnectEventKind.reconnected),
        isFalse,
      );
    });

    test('重连中：disconnected 事件（最终离线/重连失败）→ false', () {
      expect(
        resolveReconnecting(true, ReconnectEventKind.disconnected),
        isFalse,
      );
    });

    test('非重连态收到 disconnected（主动挂断）不变为 true', () {
      expect(
        resolveReconnecting(false, ReconnectEventKind.disconnected),
        isFalse,
      );
    });
  });
}
