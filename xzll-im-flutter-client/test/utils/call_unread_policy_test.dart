import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/utils/call_unread_policy.dart';

void main() {
  // 服务端 buildCallPayload 同构样本（feat-call-group）
  final groupCallEnd =
      '{"callId":"9876543210","status":2,"duration":120,"mediaType":1,'
      '"callerId":"u1","calleeId":null,"groupId":"g1","endTime":"2026-08-18"}';
  final groupCallStart =
      '{"callId":"111","status":0,"duration":0,"mediaType":2,'
      '"callerId":"u1","calleeId":null,"groupId":"g1"}';

  group('isParticipatedCallMessage（未读按 member 状态分级·客户端半边）', () {
    test('CALL_MSG(12) 终态且 callId 命中参与集合 → true（不递增未读）', () {
      expect(
        isParticipatedCallMessage(
          msgType: 12,
          content: groupCallEnd,
          participatedCallIds: const {'9876543210'},
        ),
        isTrue,
      );
    });

    test('CALL_MSG(12) 但 callId 不在参与集合 → false（未参与才计未读）', () {
      expect(
        isParticipatedCallMessage(
          msgType: 12,
          content: groupCallEnd,
          participatedCallIds: const {'other-call'},
        ),
        isFalse,
      );
    });

    test('非 CALL_MSG 消息（文本/图片等）→ false，不误伤普通未读', () {
      expect(
        isParticipatedCallMessage(
          msgType: 1,
          content: '你好',
          participatedCallIds: const {'9876543210'},
        ),
        isFalse,
      );
    });

    test('CALL_MSG 但 content 非法 JSON / 空 callId → false（脏数据不吞未读）', () {
      expect(
        isParticipatedCallMessage(
          msgType: 12,
          content: 'not-json',
          participatedCallIds: const {'9876543210'},
        ),
        isFalse,
      );
      expect(
        isParticipatedCallMessage(
          msgType: 12,
          content: '{"status":2}',
          participatedCallIds: const {''},
        ),
        isFalse,
      );
    });

    test('呼叫中消息（status=0）同样按参与集合判定（发起即参与）', () {
      expect(
        isParticipatedCallMessage(
          msgType: 12,
          content: groupCallStart,
          participatedCallIds: const {'111'},
        ),
        isTrue,
      );
    });
  });
}
