import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/jump_position.dart';

import '../helpers/chat_logic_test_helper.dart';

ChatMessage jumpMsg(String clientMsgId, String msgId) =>
    makeMessage(clientMsgId: clientMsgId, msgId: msgId);

/// 走查7轮收尾：跳转定位稳定性——轮询等待工具（根因2修复：目标消息
/// 被 lazy ListView build 后才 ensureVisible，否则静默跳过）+ 失败文案区分
/// （根因5修复：网络失败 ≠ 消息已删除）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // waitUntil 用 DateTime.now() 判超时，真实时钟下行为与生产一致；
  // 不能用 testWidgets 的 fake clock（pump 只推进 fake timer，
  // DateTime.now() 不走 fake clock → 超时分支永不触发死循环）。
  group('waitUntil', () {
    test('条件立即成立：直接返回 true', () async {
      var calls = 0;
      final ok = await waitUntil(
        test: () {
          calls++;
          return true;
        },
        interval: const Duration(milliseconds: 5),
      );
      expect(ok, isTrue);
      expect(calls, 1);
    });

    test('条件 N 帧后成立：轮询到 true', () async {
      var ready = false;
      final future = waitUntil(
        test: () => ready,
        timeout: const Duration(seconds: 1),
        interval: const Duration(milliseconds: 5),
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      ready = true;
      expect(await future, isTrue);
    });

    test('超时：返回 false（目标始终未被 build）', () async {
      final ok = await waitUntil(
        test: () => false,
        timeout: const Duration(milliseconds: 50),
        interval: const Duration(milliseconds: 5),
      );
      expect(ok, isFalse);
    });
  });

  group('jumpFailureMessage', () {
    test('网络失败：提示网络异常而非已删除', () {
      expect(jumpFailureMessage(fetchFailed: true), '网络异常，定位失败');
    });

    test('服务端确实无此消息：维持已删除提示', () {
      expect(jumpFailureMessage(fetchFailed: false), '原消息可能已删除');
    });
  });

  group('mergeWithProtectedRow', () {
    test('replace 重载时锚点保护行重新并入，不被整批替换冲掉', () {
      final anchor = jumpMsg('a42', '42');
      final current = [jumpMsg('a90', '90')];

      // replace:true 且 incoming 不含锚点（本地缓存没有该老消息）
      final result = mergeWithProtectedRow(
        current,
        [jumpMsg('a91', '91')],
        protectedRow: anchor,
        replace: true,
      );

      expect(result.map((m) => m.msgId), containsAll(['91', '42']));
    });

    test('replace 重载且 incoming 已含锚点：去重不重复', () {
      final anchor = jumpMsg('a42', '42');
      final result = mergeWithProtectedRow(
        [jumpMsg('a90', '90')],
        [jumpMsg('a91', '91'), jumpMsg('a42', '42')],
        protectedRow: anchor,
        replace: true,
      );

      expect(result.where((m) => m.msgId == '42').length, 1);
    });

    test('非 replace：保护行不参与（正常增量合并）', () {
      final anchor = jumpMsg('a42', '42');
      final result = mergeWithProtectedRow(
        [jumpMsg('a90', '90')],
        [jumpMsg('a91', '91')],
        protectedRow: anchor,
        replace: false,
      );

      expect(result.map((m) => m.msgId), isNot(contains('42')));
    });

    test('无保护行：与普通合并等价（replace 语义 current 不参与）', () {
      final result = mergeWithProtectedRow(
        [jumpMsg('a90', '90')],
        [jumpMsg('a91', '91')],
        protectedRow: null,
        replace: true,
      );

      expect(result.map((m) => m.msgId), ['91']);
    });
  });
}
