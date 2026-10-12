import 'dart:async';

/// 写操作状态机：统一关键写操作的 pending → success/fail/timeout 三路收敛。
///
/// 对应 fix-unified-write-success：客户端"不本地先行"——[begin] 后须等 [settle]
/// （服务端确认成功/失败）或超时回调才落定本地状态，不得先本地置成功。
/// 复用 SPEC-002 群撤回状态机模式（单飞阻断 + 超时兜底），按 key 独立追踪，
/// 不同写操作可并发（单飞仅防同一 key 重复发起覆盖 pending）。
class WriteOpStateMachine {
  WriteOpStateMachine({this.timeout = const Duration(seconds: 5)});

  /// 超时：到时未收敛则放弃等待（中性回调，不当硬失败——服务端响应可能只是迟到）。
  final Duration timeout;

  final Map<String, Timer> _pending = {};

  /// 是否有任一写操作在途。
  bool get hasInFlight => _pending.isNotEmpty;

  /// 指定 key 是否在途。
  bool isInFlight(String key) => _pending.containsKey(key);

  /// 进入 pending。[key] 已在途则拒绝（单飞阻断）→ 返回 false。
  /// [onTimeout] 在超时未收敛时回调。
  bool begin(String key, {void Function(String)? onTimeout}) {
    if (_pending.containsKey(key)) return false;
    _pending[key] = Timer(timeout, () {
      if (_pending.remove(key) != null) onTimeout?.call(key);
    });
    return true;
  }

  /// 收敛（成功或失败）：取消超时、清在途。
  void settle(String key) {
    _pending.remove(key)?.cancel();
  }

  /// 清全部在途（页面销毁等场景）。
  void dispose() {
    for (final t in _pending.values) {
      t.cancel();
    }
    _pending.clear();
  }
}
