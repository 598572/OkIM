/// 实时已读上报决策（纯函数）。
///
/// 停留会话页收到新消息时「见即已读」：非本人消息且已有服务端 msgId 就上报
/// 已读水位线，让发送方无需等接收方重进会话就能实时看到「已读」。
/// 群聊/单聊共用同一规则（chatType 由调用方按会话类型传 2/1）。
///
/// 修复前该条件被 `if (isGroupChat && ...)` 圈死：单聊停留在会话内收到新消息
/// 只发送达 ACK，不发 READ_RECEIPT → 发送方必须等对方重进才看到已读。
///
/// 走查12项#8：系统提示（fromUserId=0，仅存客户端本地、服务端无记录）不得
/// 作为已读锚点——其 msgId 是客户端批次雪花 id，虚高水位线会永久误判他人
/// 后续消息为已读（不同 worker 的雪花 id 不保序）。
bool isSystemTipSender(String fromUserId) {
  final id = fromUserId.trim();
  return id.isEmpty || id == '0';
}

bool shouldReportRealtimeRead({
  required String messageFromUserId,
  required String currentUserId,
  required String messageMsgId,
}) {
  return messageFromUserId != currentUserId &&
      messageMsgId.isNotEmpty &&
      !isSystemTipSender(messageFromUserId);
}
