import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/call_offer_message.dart';

/// feat-call-group 7.3：CallOfferMessage 群通话识别（groupId 非空且 scene==2）。
void main() {
  CallOfferMessage build({
    String? groupId,
    int scene = 1,
    String? groupName,
    int? inviteeCount,
  }) {
    return CallOfferMessage(
      sessionId: 123,
      from: 1001,
      to: 2002,
      callType: 1,
      roomName: 'room_123',
      time: 0,
      groupId: groupId,
      scene: scene,
      groupName: groupName,
      inviteeCount: inviteeCount,
    );
  }

  group('isGroupCall 群通话来电识别', () {
    test('groupId 非空且 scene=2 → 群通话', () {
      expect(build(groupId: '9001', scene: 2).isGroupCall, isTrue);
    });

    test('groupId 非空但 scene=1（c2c）→ 非群通话', () {
      expect(build(groupId: '9001', scene: 1).isGroupCall, isFalse);
    });

    test('groupId 为空（c2c 不下发）→ 非群通话', () {
      expect(build(scene: 2).isGroupCall, isFalse);
    });

    test('缺省 scene 默认 1（c2c），不误判群通话', () {
      expect(build(groupId: '9001').isGroupCall, isFalse);
    });
  });
}
