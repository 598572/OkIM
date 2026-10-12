/// 任务 8.1（feat-call-robustness-quality）：LiveKit 重连状态翻转纯逻辑。
///
/// LiveKitService 把 Room 事件映射为 [ReconnectEventKind] 后经此函数
/// 推导 isReconnecting，逻辑单测钉死，事件接线本身依赖 native 需真机验证。
enum ReconnectEventKind { reconnecting, reconnected, disconnected }

/// 重连中 = 最近一次收到 reconnecting 且尚未 reconnected/disconnected。
bool resolveReconnecting(bool current, ReconnectEventKind kind) {
  switch (kind) {
    case ReconnectEventKind.reconnecting:
      return true;
    case ReconnectEventKind.reconnected:
    case ReconnectEventKind.disconnected:
      return false;
  }
}
