import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/enum/message_type.dart';

/// getCallSummary 纯函数单测（feat-call-c2c-experience 5.3）
///
/// payload: {callId,status,duration,mediaType,callerId,calleeId,endTime,reason?}
/// status: 2=已结束, 3=无人接听, 4=已拒绝；reason: 1=手动拒绝, 2=忙线, 3=超时
void main() {
  group('getCallSummary', () {
    test('status=2 duration>0: 通话 MM:SS', () {
      final payload = jsonEncode({
        'callId': 'c1',
        'status': 2,
        'duration': 65,
        'mediaType': 2,
        'callerId': '1001',
        'calleeId': '1002',
        'endTime': '2026-08-13 10:00:00',
      });
      expect(MessageType.getCallSummary(payload), '通话 01:05');
    });

    test('status=2 duration<60: 通话 00:SS', () {
      final payload = jsonEncode({'status': 2, 'duration': 5});
      expect(MessageType.getCallSummary(payload), '通话 00:05');
    });

    test('status=2 duration=0: 已取消（呼出方主动取消）', () {
      final payload = jsonEncode({
        'status': 2,
        'duration': 0,
        'callerId': '1001',
        'calleeId': '1002',
      });
      expect(MessageType.getCallSummary(payload), '已取消');
    });

    test('status=3: 未接来电', () {
      final payload = jsonEncode({
        'status': 3,
        'duration': 0,
        'reason': 3,
        'callerId': '1002',
        'calleeId': '1001',
      });
      expect(MessageType.getCallSummary(payload), '未接来电');
    });

    test('status=4 reason=1: 已拒绝（手动拒绝）', () {
      final payload = jsonEncode({
        'status': 4,
        'reason': 1,
        'callerId': '1001',
        'calleeId': '1002',
      });
      expect(MessageType.getCallSummary(payload), '已拒绝');
    });

    test('status=4 reason=2: 对方忙（忙线）', () {
      final payload = jsonEncode({
        'status': 4,
        'reason': 2,
        'callerId': '1001',
        'calleeId': '1002',
      });
      expect(MessageType.getCallSummary(payload), '对方忙');
    });

    test('status=4 reason=3（超时）: 已拒绝（非忙线分支兜底）', () {
      final payload = jsonEncode({'status': 4, 'reason': 3});
      expect(MessageType.getCallSummary(payload), '已拒绝');
    });

    test('status=4 缺省 reason: 已拒绝', () {
      final payload = jsonEncode({'status': 4});
      expect(MessageType.getCallSummary(payload), '已拒绝');
    });

    test('content 为 null: [通话]', () {
      expect(MessageType.getCallSummary(null), '[通话]');
    });

    test('content 为空字符串: [通话]', () {
      expect(MessageType.getCallSummary(''), '[通话]');
    });

    test('content 为非法 JSON: [通话]', () {
      expect(MessageType.getCallSummary('not a json'), '[通话]');
    });

    test('content 为合法 JSON 但非对象（数组）: [通话]', () {
      expect(MessageType.getCallSummary('[1,2,3]'), '[通话]');
    });

    test('status 为非终态(0/1): 通话（无法归纳的进行态）', () {
      expect(
        MessageType.getCallSummary(jsonEncode({'status': 0})),
        '通话',
      );
      expect(
        MessageType.getCallSummary(jsonEncode({'status': 1})),
        '通话',
      );
    });

    test('status 字段缺失: 通话', () {
      expect(
        MessageType.getCallSummary(jsonEncode({'callId': 'c1'})),
        '通话',
      );
    });

    test('duration 字段为字符串数字: 正常解析', () {
      // 服务端字段可能以字符串下发，_toInt 兼容
      final payload = jsonEncode({'status': 2, 'duration': '120'});
      expect(MessageType.getCallSummary(payload), '通话 02:00');
    });

    test('status 为字符串数字: 正常解析', () {
      final payload = jsonEncode({'status': '3'});
      expect(MessageType.getCallSummary(payload), '未接来电');
    });
  });

  /// feat-call-group 8.1：群通话 CALL_MSG（payload 含 groupId）加「群通话」前缀
  group('getCallSummary 群通话', () {
    test('群通话 status=2 duration>0: 群通话 MM:SS', () {
      final payload = jsonEncode({
        'callId': 'c1',
        'status': 2,
        'duration': 65,
        'mediaType': 1,
        'groupId': '888001',
        'callerId': '1001',
      });
      expect(MessageType.getCallSummary(payload), '群通话 01:05');
    });

    test('群通话 status=2 duration=0: 群通话已取消', () {
      final payload = jsonEncode({'status': 2, 'duration': 0, 'groupId': '888001'});
      expect(MessageType.getCallSummary(payload), '群通话已取消');
    });

    test('群通话 status=3: 群通话未接来电', () {
      final payload = jsonEncode({
        'status': 3,
        'duration': 0,
        'reason': 3,
        'groupId': '888001',
      });
      expect(MessageType.getCallSummary(payload), '群通话未接来电');
    });

    test('群通话 status=4 reason=1: 群通话已拒绝', () {
      final payload = jsonEncode({'status': 4, 'reason': 1, 'groupId': '888001'});
      expect(MessageType.getCallSummary(payload), '群通话已拒绝');
    });

    test('群通话 status=4 reason=2: 群通话对方忙', () {
      final payload = jsonEncode({'status': 4, 'reason': 2, 'groupId': '888001'});
      expect(MessageType.getCallSummary(payload), '群通话对方忙');
    });

    test('群通话 status 非终态(0/1): 群通话', () {
      expect(
        MessageType.getCallSummary(jsonEncode({'status': 0, 'groupId': '888001'})),
        '群通话',
      );
      expect(
        MessageType.getCallSummary(jsonEncode({'status': 1, 'groupId': '888001'})),
        '群通话',
      );
    });

    test('groupId 为空串: 视为 c2c 不加前缀（服务端 c2c 不写 groupId，空串兜底）', () {
      final payload = jsonEncode({'status': 3, 'groupId': ''});
      expect(MessageType.getCallSummary(payload), '未接来电');
    });

    test('groupId 为数字类型: toString 后仍识别为群通话', () {
      final payload = jsonEncode({'status': 3, 'groupId': 888001});
      expect(MessageType.getCallSummary(payload), '群通话未接来电');
    });

    test('同 payload 无 groupId: 单聊文案不回归', () {
      final c2c = jsonEncode({'status': 3, 'duration': 0, 'reason': 3});
      final group = jsonEncode({'status': 3, 'duration': 0, 'reason': 3, 'groupId': '888001'});
      expect(MessageType.getCallSummary(c2c), '未接来电');
      expect(MessageType.getCallSummary(group), '群通话未接来电');
    });
  });

  /// feat-call-group 8.2：CallPayload 解析（通话历史/未接红点共用数据源）
  group('CallPayload.tryParse', () {
    test('完整群通话 payload → 字段解析正确且 isGroup', () {
      final p = CallPayload.tryParse(jsonEncode({
        'callId': '123',
        'status': 3,
        'duration': 0,
        'mediaType': 2,
        'groupId': '888001',
        'callerId': '1001',
        'calleeId': null,
        'reason': 3,
      }));
      expect(p, isNotNull);
      expect(p!.callId, '123');
      expect(p.status, 3);
      expect(p.duration, 0);
      expect(p.mediaType, 2);
      expect(p.groupId, '888001');
      expect(p.callerId, '1001');
      expect(p.reason, 3);
      expect(p.isGroup, isTrue);
    });

    test('c2c payload（无 groupId）→ isGroup 为 false', () {
      final p = CallPayload.tryParse(jsonEncode({'callId': '1', 'status': 2, 'duration': 10}));
      expect(p, isNotNull);
      expect(p!.isGroup, isFalse);
    });

    test('null/空串/非法 JSON/非对象 JSON → null', () {
      expect(CallPayload.tryParse(null), isNull);
      expect(CallPayload.tryParse(''), isNull);
      expect(CallPayload.tryParse('not a json'), isNull);
      expect(CallPayload.tryParse('[1,2,3]'), isNull);
    });

    test('status/duration 为字符串数字 → 兼容解析', () {
      final p = CallPayload.tryParse(jsonEncode({'status': '3', 'duration': '65', 'groupId': '888001'}));
      expect(p!.status, 3);
      expect(p.duration, 65);
    });
  });

  group('MessageType.getSummary call 分支', () {
    test('msgFormat=12 走 getCallSummary', () {
      final payload = jsonEncode({'status': 3});
      expect(
        MessageType.getSummary(12, content: payload),
        '未接来电',
      );
    });

    test('msgFormat=12 content 为空: [通话]', () {
      expect(MessageType.getSummary(12, content: null), '[通话]');
    });
  });
}
