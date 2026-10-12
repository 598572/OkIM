import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/social/greeting.dart';

/// PP-071：招呼列表发送者身份恒空白。
///
/// 服务端补昵称前（或补全失败时）`nickname` 为空，直接渲染 `Text(g.nickname)`
/// 是一片空白 —— 用户不知道是谁打的招呼，接受/拒绝只能盲选。
/// 本组用例钉住客户端兜底：既不空白，也不暴露完整内部 ID。
void main() {
  Greeting build({String nickname = '', String fromUserId = ''}) => Greeting(
    id: '1',
    fromUserId: fromUserId,
    toUserId: '200',
    content: '你好',
    nickname: nickname,
  );

  group('Greeting.displayName 兜底', () {
    test('有昵称 → 用昵称', () {
      expect(
        build(nickname: '张三丰', fromUserId: '146537920').displayName,
        '张三丰',
      );
    });

    test('昵称为空白字符 → 视为无昵称（不留空白）', () {
      expect(
        build(nickname: '   ', fromUserId: '146537920').displayName,
        '用户7920',
      );
    });

    test('无昵称 → 用「用户+尾号 4 位」占位', () {
      expect(build(fromUserId: '146537920').displayName, '用户7920');
    });

    test('短 id（≤4 位）→ 全用，不越界', () {
      expect(build(fromUserId: '123').displayName, '用户123');
      expect(build(fromUserId: '1234').displayName, '用户1234');
    });

    test('id 也为空 → 「用户」，不抛异常', () {
      expect(build().displayName, '用户');
    });
  });
}
