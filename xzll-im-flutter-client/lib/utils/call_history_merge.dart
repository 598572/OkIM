import 'package:xzll_im_flutter_client/models/domain/call_session.dart';

/// 通话历史合并（feat-call-group 8.2）：REST /history 会话 + 本地群通话 CALL_MSG 补齐记录。
///
/// 背景：REST 按 callerId/calleeId 过滤，群通话 calleeId=null，被邀成员查不到，
/// 从本地群消息侧补齐（CallSession.fromGroupCallMessage）。
/// 规则：
/// 1. 以 callId 去重——REST 已返回的（如发起人自己的群通话）优先，消息侧重复跳过；
///    消息侧自身重复（同 callId 多条）也只保留第一条；
/// 2. 按 createTime 倒序；Dart sort 不稳定，createTime 相同用 callId 决胜出全序。
/// 纯函数：通话历史列表与未接红点（CallBadgeService）共用。
List<CallSession> mergeCallHistory(
  List<CallSession> restSessions,
  List<CallSession> groupMsgSessions,
) {
  final callIds = restSessions.map((s) => s.callId).toSet();
  final merged = List<CallSession>.from(restSessions);
  for (final session in groupMsgSessions) {
    // 无 callId 的脏记录没有去重键，丢弃防重复
    if (session.callId.isEmpty) continue;
    if (callIds.add(session.callId)) {
      merged.add(session);
    }
  }
  merged.sort((a, b) {
    final cmp = b.createTime.compareTo(a.createTime);
    if (cmp != 0) return cmp;
    return b.callId.compareTo(a.callId);
  });
  return merged;
}
