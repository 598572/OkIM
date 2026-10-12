/// 消息表情回应（reaction）本地存储 key（纯函数，单测覆盖）。
///
/// 照稿 wireBubbles 的 .reaction 角标：reaction 仅本地闭环（不进协议），
/// 会话内按消息稳定 key 存储。服务器 msgId 优先，无 msgId（发送中/失败
/// 的本地消息）回退 clientMsgId，保证气泡换 status 也不丢 reaction。
class ReactionStore {
  ReactionStore._();

  /// 消息 reaction 存储 key；两 id 均空时返回 null（不存储）。
  static String? key(String msgId, String clientMsgId) {
    if (msgId.isNotEmpty) return msgId;
    if (clientMsgId.isNotEmpty) return clientMsgId;
    return null;
  }
}
