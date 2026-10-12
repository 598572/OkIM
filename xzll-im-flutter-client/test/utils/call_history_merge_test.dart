import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/call_session.dart';
import 'package:xzll_im_flutter_client/utils/call_history_merge.dart';

/// feat-call-group 8.2：通话历史合并纯函数单测。
///
/// 数据源：REST /history（只回 callerId/calleeId 命中的会话，群通话被邀成员查不到）
/// + 本地群通话 CALL_MSG 补齐记录。按 callId 去重、createTime 倒序。
CallSession _session(
  String callId, {
  DateTime? createTime,
  int status = 2,
  String? groupId,
  int? scene,
}) {
  return CallSession(
    callId: callId,
    callerId: '1001',
    calleeId: '1002',
    mediaType: 1,
    status: status,
    createTime: createTime ?? DateTime(2026, 8, 14, 10, 0),
    groupId: groupId,
    scene: scene,
  );
}

void main() {
  group('mergeCallHistory', () {
    test('消息侧新记录（REST 无此 callId）→ 追加并按时间倒序插入', () {
      final rest = [
        _session('a', createTime: DateTime(2026, 8, 14, 12, 0)),
        _session('b', createTime: DateTime(2026, 8, 14, 10, 0)),
      ];
      final groupMsg = [
        _session('c', createTime: DateTime(2026, 8, 14, 11, 0), groupId: 'g1', scene: 2),
      ];
      final merged = mergeCallHistory(rest, groupMsg);
      expect(merged.map((e) => e.callId).toList(), ['a', 'c', 'b']);
    });

    test('callId 与 REST 重复（发起人自己的群通话两条源都有）→ 消息侧跳过', () {
      final rest = [
        _session('same', createTime: DateTime(2026, 8, 14, 12, 0), groupId: 'g1', scene: 2),
      ];
      final groupMsg = [
        _session('same', createTime: DateTime(2026, 8, 14, 12, 0), groupId: 'g1', scene: 2, status: 3),
      ];
      final merged = mergeCallHistory(rest, groupMsg);
      expect(merged.length, 1);
      // REST 优先，不被消息侧覆盖
      expect(merged.first.status, 2);
    });

    test('消息侧空列表 → REST 原样返回', () {
      final rest = [
        _session('a', createTime: DateTime(2026, 8, 14, 12, 0)),
        _session('b', createTime: DateTime(2026, 8, 14, 10, 0)),
      ];
      expect(mergeCallHistory(rest, []).length, 2);
      expect(mergeCallHistory(rest, []).map((e) => e.callId).toList(), ['a', 'b']);
    });

    test('两侧都空 → 空列表', () {
      expect(mergeCallHistory([], []), isEmpty);
    });

    test('消息侧无 callId 的脏记录 → 丢弃（无去重键不能进列表）', () {
      final groupMsg = [
        _session('', groupId: 'g1', scene: 2), // fromGroupCallMessage 已兜底 msgId，此处钉守卫
      ];
      expect(mergeCallHistory([], groupMsg), isEmpty);
    });

    test('多条消息侧记录含重复 callId → 只保留第一条', () {
      final groupMsg = [
        _session('x', createTime: DateTime(2026, 8, 14, 11, 0), groupId: 'g1', scene: 2),
        _session('x', createTime: DateTime(2026, 8, 14, 10, 0), groupId: 'g1', scene: 2),
      ];
      final merged = mergeCallHistory([], groupMsg);
      expect(merged.length, 1);
      // 时间新的那条（列表第一条）保留
      expect(merged.first.createTime, DateTime(2026, 8, 14, 11, 0));
    });

    test('createTime 相同 → callId 决胜出全序（Dart sort 不稳定需全序兜底）', () {
      final t = DateTime(2026, 8, 14, 12, 0);
      final merged = mergeCallHistory(
        [_session('b', createTime: t)],
        [_session('a', createTime: t, groupId: 'g1', scene: 2)],
      );
      expect(merged.map((e) => e.callId).toList(), ['b', 'a']);
    });
  });
}
