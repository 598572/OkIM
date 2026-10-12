import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/utils/write_op_state_machine.dart';

/// 写操作状态机 helper 测试（fix-unified-write-success）。
///
/// 对应 spec「客户端不本地先行」+ design「写操作 pending→success/fail/timeout
/// 三路收敛（复用 SPEC-002 撤回状态机模式）」。RED-first：先写测试钉契约。
void main() {
  late WriteOpStateMachine sm;

  setUp(() {
    sm = WriteOpStateMachine(timeout: const Duration(milliseconds: 50));
  });
  tearDown(() => sm.dispose());

  test('WO1: begin → pending；settle → 落定（spec 写操作状态机）', () {
    expect(sm.begin('k1'), isTrue);
    expect(sm.hasInFlight, isTrue);
    expect(sm.isInFlight('k1'), isTrue);
    sm.settle('k1');
    expect(sm.hasInFlight, isFalse);
  });

  test('WO2: 同一 key 在途时再次 begin → 单飞阻断（false），不重复登记', () {
    expect(sm.begin('k1'), isTrue);
    expect(sm.begin('k1'), isFalse); // 已在途，拒绝
    expect(sm.hasInFlight, isTrue); // 仍只有一个在途
  });

  test('WO3: 超时未收敛 → onTimeout 回调 + 清在途（spec 超时三路收敛）', () async {
    String? timedOut;
    expect(sm.begin('k1', onTimeout: (k) => timedOut = k), isTrue);
    await Future.delayed(const Duration(milliseconds: 90));
    expect(timedOut, 'k1');
    expect(sm.isInFlight('k1'), isFalse);
  });

  test('WO4: settle 在超时前收敛 → onTimeout 不触发', () async {
    String? timedOut;
    sm.begin('k1', onTimeout: (k) => timedOut = k);
    sm.settle('k1'); // 超时前收敛
    await Future.delayed(const Duration(milliseconds: 90));
    expect(timedOut, isNull);
  });

  test('WO5: 不同 key 可并发在途；dispose 清全部', () {
    expect(sm.begin('k1'), isTrue);
    expect(sm.begin('k2'), isTrue); // 不同 key，不互斥
    expect(sm.hasInFlight, isTrue);
    sm.dispose();
    expect(sm.hasInFlight, isFalse);
  });
}
