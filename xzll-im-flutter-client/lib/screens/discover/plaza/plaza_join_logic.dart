/// 群广场审核制纯逻辑（可单测）：
/// - 加群按钮三态（加入 / 申请中 / 已加入）
/// - 我发出的申请列表 → 按钮态映射（待审→申请中；已同意→已加入；已拒绝→可重新申请）
/// - 服务端 join 错误文案 → 结果归类
library;

import 'plaza_join_request.dart';

/// 加群按钮三态：idle=「加入」可点 / pending=「申请中」置灰禁点 / joined=「已加入」
enum PlazaJoinButtonState { idle, pending, joined }

/// 按钮态判定：本地已加入 > 我有待审申请 > 可申请。
PlazaJoinButtonState plazaJoinButtonState({
  required bool joined,
  required bool hasPendingRequest,
}) {
  if (joined) return PlazaJoinButtonState.joined;
  if (hasPendingRequest) return PlazaJoinButtonState.pending;
  return PlazaJoinButtonState.idle;
}

/// 我发出的申请列表 → groupId 到终态的映射（后到覆盖先到）：
/// - status 0（待审）→ pending
/// - status 1（已同意）→ joined
/// - status 2（已拒绝）→ 不映射（可重新申请）
enum _MineOutcome { pending, joined, rejected }

Map<String, _MineOutcome> _mineOutcomeByGroup(List<PlazaJoinRequest> mine) {
  final map = <String, _MineOutcome>{};
  for (final r in mine) {
    if (r.groupId.isEmpty) continue;
    switch (r.status) {
      case 0:
        map[r.groupId] = _MineOutcome.pending;
      case 1:
        map[r.groupId] = _MineOutcome.joined;
      case 2:
        map[r.groupId] = _MineOutcome.rejected;
    }
  }
  return map;
}

/// 待审申请的 groupId 集合（渲染「申请中」按钮态）。
Set<String> pendingGroupIds(List<PlazaJoinRequest> mine) {
  return {
    for (final e in _mineOutcomeByGroup(mine).entries)
      if (e.value == _MineOutcome.pending) e.key
  };
}

/// 已同意申请的 groupId 集合（渲染「已加入」按钮态）。
Set<String> approvedGroupIds(List<PlazaJoinRequest> mine) {
  return {
    for (final e in _mineOutcomeByGroup(mine).entries)
      if (e.value == _MineOutcome.joined) e.key
  };
}

/// join 接口非 ok 时错误文案归类：
/// - 含「已加入」/「已是」→ 已是群成员
/// - 含「待审核」/「等待」/「审核」→ 已有待审申请（重复提交）
/// - 其余 → 普通失败
PlazaJoinErrorKind classifyJoinError(String msg) {
  if (msg.contains('已加入') || msg.contains('已是')) {
    return PlazaJoinErrorKind.alreadyJoined;
  }
  if (msg.contains('待审核') || msg.contains('等待') || msg.contains('审核')) {
    return PlazaJoinErrorKind.duplicatePending;
  }
  return PlazaJoinErrorKind.failed;
}

enum PlazaJoinErrorKind { alreadyJoined, duplicatePending, failed }
