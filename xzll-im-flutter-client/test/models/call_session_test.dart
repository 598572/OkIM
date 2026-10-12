import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/call_session.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';

/// fix-call-initiate-link 3.5：CallSession.fromJson null 兜底（spec Req3）。
///
/// V1 createTime=null 触发 DateTime.parse(null as String) 崩溃；改后 null/缺失兜底 epoch 不崩。
void main() {
  group('CallSession.fromJson createTime null 兜底', () {
    test('createTime 存在 → 正确解析', () {
      final s = CallSession.fromJson({
        'callId': '123456789012345',
        'callerId': '1001',
        'calleeId': '1002',
        'roomName': 'room_1',
        'mediaType': 1,
        'status': 0,
        'createTime': '2026-08-12T10:00:00',
      });
      expect(s.createTime, isNotNull);
      expect(s.callId, '123456789012345');
    });

    test('createTime 为 null → 兜底 epoch 不崩（spec Req3）', () {
      final s = CallSession.fromJson({
        'callId': '123456789012345',
        'callerId': '1001',
        'calleeId': '1002',
        'roomName': 'room_1',
        'mediaType': 1,
        'status': 0,
        'createTime': null,
      });
      expect(s.createTime, DateTime.fromMillisecondsSinceEpoch(0));
    });

    test('createTime 缺失 → 兜底 epoch 不崩', () {
      final s = CallSession.fromJson({
        'callId': '123456789012345',
        'callerId': '1001',
        'calleeId': '1002',
        'mediaType': 1,
        'status': 0,
      });
      expect(s.createTime, DateTime.fromMillisecondsSinceEpoch(0));
    });
  });

  /// feat-call-group 5.2：群通话会话字段（groupId/scene/memberIds），
  /// 且群通话响应 calleeId 可为 null（服务端 setCalleeId(null)，无单一被叫）。
  group('CallSession.fromJson 群通话字段', () {
    test('群通话响应 → groupId/scene/memberIds 解析，calleeId null 兜底空串', () {
      final s = CallSession.fromJson({
        'callId': '123456789012345',
        'callerId': '1001',
        'calleeId': null,
        'groupId': '888001',
        'roomName': 'room_123456789012345',
        'mediaType': 1,
        'scene': 2,
        'status': 0,
        'memberIds': ['1002', '1003'],
        'createTime': '2026-08-14T10:00:00',
      });
      expect(s.groupId, '888001');
      expect(s.scene, 2);
      expect(s.memberIds, ['1002', '1003']);
      expect(s.calleeId, '');
      expect(s.isGroupScene, isTrue);
    });

    test('群通话响应 calleeId 缺失 → 兜底空串不崩', () {
      final s = CallSession.fromJson({
        'callId': '123456789012345',
        'callerId': '1001',
        'groupId': '888001',
        'roomName': 'room_1',
        'mediaType': 2,
        'scene': 2,
        'status': 0,
      });
      expect(s.calleeId, '');
    });

    test('旧 c2c 响应（群字段缺失）→ 新字段为 null，isGroupScene 为 false', () {
      final s = CallSession.fromJson({
        'callId': '123456789012345',
        'callerId': '1001',
        'calleeId': '1002',
        'roomName': 'room_1',
        'mediaType': 1,
        'status': 0,
        'createTime': '2026-08-12T10:00:00',
      });
      expect(s.groupId, isNull);
      expect(s.scene, isNull);
      expect(s.memberIds, isNull);
      expect(s.isGroupScene, isFalse);
    });
  });

  /// feat-call-group 8.2：群通话 CALL_MSG（payload 含 groupId）→ CallSession。
  /// 背景：/history REST 按 callerId/calleeId 过滤，群通话 calleeId=null 被邀成员查不到，
  /// 从本地群消息侧补齐通话历史/未接红点数据源。
  group('CallSession.fromGroupCallMessage', () {
    ChatMessage groupCallMsg({
      String content = '',
      String msgId = 's-1',
      DateTime? timestamp,
    }) {
      return ChatMessage(
        clientMsgId: 'c-1',
        msgId: msgId,
        content: content,
        fromUserId: '1001',
        toUserId: '888001',
        type: MessageType.call.code,
        status: MessageStatus.unRead,
        timestamp: timestamp ?? DateTime(2026, 8, 14, 10, 0),
        chatId: '100-2-888001',
      );
    }

    test('群通话 CALL_MSG → 映射为 scene=2 会话记录', () {
      final msg = groupCallMsg(
        content: jsonEncode({
          'callId': '123456789012345',
          'status': 3,
          'duration': 0,
          'mediaType': 2,
          'groupId': '888001',
          'callerId': '1001',
          'calleeId': null,
          'reason': 3,
        }),
      );
      final s = CallSession.fromGroupCallMessage(msg);
      expect(s, isNotNull);
      expect(s!.callId, '123456789012345');
      expect(s.callerId, '1001');
      expect(s.calleeId, ''); // 群通话无单一被叫
      expect(s.mediaType, 2);
      expect(s.status, 3);
      expect(s.duration, 0);
      expect(s.groupId, '888001');
      expect(s.scene, 2);
      expect(s.isGroupScene, isTrue);
      expect(s.createTime, msg.timestamp);
    });

    test('c2c CALL_MSG（payload 无 groupId）→ null', () {
      final msg = groupCallMsg(
        content: jsonEncode({'callId': '1', 'status': 2, 'duration': 30}),
      );
      expect(CallSession.fromGroupCallMessage(msg), isNull);
    });

    test('content 非法 JSON → null（跳过脏数据不崩）', () {
      expect(CallSession.fromGroupCallMessage(groupCallMsg(content: 'not json')), isNull);
      expect(CallSession.fromGroupCallMessage(groupCallMsg(content: '')), isNull);
    });

    test('payload 缺 callId → 兜底消息 msgId（保住去重键）', () {
      final msg = groupCallMsg(
        msgId: 's-fallback',
        content: jsonEncode({'status': 3, 'groupId': '888001'}),
      );
      final s = CallSession.fromGroupCallMessage(msg);
      expect(s!.callId, 's-fallback');
    });

    test('payload 缺 callerId → 兜底消息 fromUserId', () {
      final msg = groupCallMsg(
        content: jsonEncode({'callId': '1', 'status': 3, 'groupId': '888001'}),
      );
      final s = CallSession.fromGroupCallMessage(msg);
      expect(s!.callerId, '1001');
    });

    test('mediaType 缺失 → 兜底 1（视频）', () {
      final msg = groupCallMsg(
        content: jsonEncode({'callId': '1', 'status': 2, 'groupId': '888001'}),
      );
      expect(CallSession.fromGroupCallMessage(msg)!.mediaType, 1);
    });
  });
}
