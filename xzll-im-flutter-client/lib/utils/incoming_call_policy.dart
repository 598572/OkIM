import 'package:xzll_im_flutter_client/models/domain/call_offer_message.dart';

/// 来电并发归组判定结果（feat-call-group design D5）
enum IncomingCallDecision {
  /// 正常振铃：置 currentCall 并跳来电页/发系统通知
  ring,

  /// 同一 sessionId 重复邀请（170 重发/多端同步/已接通后重推）：去重忽略，不自动拒
  duplicate,

  /// 排队：当前已有来电在振铃，群通话邀请不忙线拒，等当前来电结束后再振铃
  queued,

  /// 本人已在任一活跃通话中（主叫或被叫）：忙线自动拒（reason=2）
  busy,
}

/// 来电并发归组判定（纯逻辑，feat-call-group 7.1，供 CallManagerService 调用）
///
/// 规则（design D5「currentCall 按 sessionId 归组」）：
/// 1. 同 sessionId 重复邀请一律去重（正在振铃/已在通话/已在排队中）；
/// 2. 本人已在任一活跃通话（含作为主叫发起，此时无 currentCall）→ 忙线拒；
/// 3. 群通话邀请在「仅有来电振铃」时不忙线拒，排队等待；
/// 4. 单聊来电保留原「已有 currentCall 即忙线自动拒」语义，不回归。
IncomingCallDecision resolveIncomingCallDecision({
  required CallOfferMessage offer,
  CallOfferMessage? ringing,
  int? activeCallSessionId,
  Set<int> queuedGroupSessionIds = const {},
}) {
  // 同一 sessionId 重复邀请：去重，不触发忙线自动拒
  if (ringing?.sessionId == offer.sessionId ||
      activeCallSessionId == offer.sessionId ||
      queuedGroupSessionIds.contains(offer.sessionId)) {
    return IncomingCallDecision.duplicate;
  }

  // 本人已在任一活跃通话（主叫发起时无 currentCall，靠 activeCallSessionId 判定）
  if (activeCallSessionId != null) {
    return IncomingCallDecision.busy;
  }

  if (offer.isGroupCall) {
    // 群通话邀请：已有来电在振铃不忙线拒，排队等当前来电结束
    if (ringing != null) return IncomingCallDecision.queued;
    return IncomingCallDecision.ring;
  }

  // 单聊来电：保留原「已有 currentCall 即忙线自动拒」语义
  if (ringing != null) return IncomingCallDecision.busy;
  return IncomingCallDecision.ring;
}
