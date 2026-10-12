import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/call_offer_message.dart';
import 'package:xzll_im_flutter_client/utils/incoming_call_policy.dart';

/// feat-call-group 7.1/7.4：来电并发归组判定纯逻辑测试。
/// 钉住 design D5：群通话邀请不触发忙线自动拒、同 sessionId 去重、
/// 本人已在活跃通话仍忙线拒、单聊原语义不回归。
void main() {
  CallOfferMessage buildOffer({
    required int sessionId,
    String? groupId,
    int scene = 1,
  }) {
    return CallOfferMessage(
      sessionId: sessionId,
      from: 1001,
      to: 2002,
      callType: 1,
      roomName: 'room_$sessionId',
      time: 0,
      groupId: groupId,
      scene: scene,
      groupName: groupId != null ? '测试群' : null,
      inviteeCount: groupId != null ? 3 : null,
    );
  }

  // 群通话邀请（groupId 非空 + scene=2）
  CallOfferMessage groupOffer(int sessionId) =>
      buildOffer(sessionId: sessionId, groupId: '9001', scene: 2);

  // 单聊来电
  CallOfferMessage c2cOffer(int sessionId) => buildOffer(sessionId: sessionId);

  group('resolveIncomingCallDecision 并发归组判定', () {
    test('空闲时收到群通话邀请 → 正常振铃', () {
      final decision = resolveIncomingCallDecision(offer: groupOffer(1));
      expect(decision, IncomingCallDecision.ring);
    });

    test('空闲时收到单聊来电 → 正常振铃（原语义不回归）', () {
      final decision = resolveIncomingCallDecision(offer: c2cOffer(1));
      expect(decision, IncomingCallDecision.ring);
    });

    test('群通话 A 振铃中，同一 sessionId 的 170 重发 → 去重，不忙线误拒', () {
      final decision = resolveIncomingCallDecision(
        offer: groupOffer(1),
        ringing: groupOffer(1),
      );
      expect(decision, IncomingCallDecision.duplicate);
    });

    test('已在群通话 A 通话中（activeCall=A），A 的 170 重推 → 去重', () {
      final decision = resolveIncomingCallDecision(
        offer: groupOffer(1),
        activeCallSessionId: 1,
      );
      expect(decision, IncomingCallDecision.duplicate);
    });

    test('群通话 A 振铃中，群通话 B 邀请到达 → 排队，不忙线拒', () {
      final decision = resolveIncomingCallDecision(
        offer: groupOffer(2),
        ringing: groupOffer(1),
      );
      expect(decision, IncomingCallDecision.queued);
    });

    test('排队中的群通话 B 再次收到 170 → 去重', () {
      final decision = resolveIncomingCallDecision(
        offer: groupOffer(2),
        ringing: groupOffer(1),
        queuedGroupSessionIds: {2},
      );
      expect(decision, IncomingCallDecision.duplicate);
    });

    test('单聊来电振铃中，群通话邀请到达 → 排队，不忙线误拒', () {
      final decision = resolveIncomingCallDecision(
        offer: groupOffer(2),
        ringing: c2cOffer(1),
      );
      expect(decision, IncomingCallDecision.queued);
    });

    test('群通话振铃中，单聊来电到达 → 忙线自动拒（原语义保留）', () {
      final decision = resolveIncomingCallDecision(
        offer: c2cOffer(2),
        ringing: groupOffer(1),
      );
      expect(decision, IncomingCallDecision.busy);
    });

    test('单聊 A 振铃中，单聊 B 到达 → 忙线自动拒（原语义不回归）', () {
      final decision = resolveIncomingCallDecision(
        offer: c2cOffer(2),
        ringing: c2cOffer(1),
      );
      expect(decision, IncomingCallDecision.busy);
    });

    test('本人作为主叫在通话中（无 currentCall），群通话邀请 → 忙线拒', () {
      final decision = resolveIncomingCallDecision(
        offer: groupOffer(2),
        activeCallSessionId: 1,
      );
      expect(decision, IncomingCallDecision.busy);
    });

    test('本人作为被叫在通话中（currentCall 仍在），另一群通话邀请 → 忙线拒', () {
      final decision = resolveIncomingCallDecision(
        offer: groupOffer(2),
        ringing: groupOffer(1),
        activeCallSessionId: 1,
      );
      expect(decision, IncomingCallDecision.busy);
    });

    test('本人作为主叫在通话中，单聊来电 → 忙线拒（不再串台压页）', () {
      final decision = resolveIncomingCallDecision(
        offer: c2cOffer(2),
        activeCallSessionId: 1,
      );
      expect(decision, IncomingCallDecision.busy);
    });
  });
}
