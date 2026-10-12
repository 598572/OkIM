/// 任务 7（feat-call-robustness-quality）：来电通知 id 溢出修复。
///
/// 缺陷（runId feat-call-group-01）：64 位 sessionId 直接当 Android 通知 id，
/// 挂断取消通知时平台通道抛 ZoneError（int 溢出 32 位）。
/// 方案：稳定恒等映射——同一 callId 弹出与取消恒得同一 32 位非负 id。
int notificationIdFromCallId(String callId) {
  return callId.hashCode & 0x7fffffff;
}
