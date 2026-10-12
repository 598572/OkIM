import 'package:xzll_im_flutter_client/models/enum/message_type.dart';

/// 未读按 member 状态分级·客户端半边（feat-call-robustness-quality 任务组6/8）。
///
/// 群通话终态 CALL_MSG(msgFormat=12) 到达在线成员时，服务端消费侧只管离线分支，
/// 在线成员未读 +1 由客户端 _updateConversationOnNewMessage 决定——
/// 本机参与过的通话（发起/接听进过通话页）不递增未读。
/// 判定为纯逻辑：msgType + content JSON 解析 callId + 本机参与集合。
bool isParticipatedCallMessage({
  required int msgType,
  required String content,
  required Set<String> participatedCallIds,
}) {
  if (msgType != MessageType.call.code) return false;
  final payload = CallPayload.tryParse(content);
  if (payload == null || payload.callId.isEmpty) return false;
  return participatedCallIds.contains(payload.callId);
}
