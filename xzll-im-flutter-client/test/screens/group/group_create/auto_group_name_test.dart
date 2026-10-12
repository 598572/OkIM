import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/group/group_create/group_create_logic.dart';

/// s-newgroup 自动群名（照稿 renderNewGroup：前两名 + … + 的群聊）
void main() {
  test('空列表兜底', () {
    expect(autoGroupName([]), '群聊');
    expect(autoGroupName(['', '']), '群聊');
  });

  test('两人：A、B的群聊', () {
    expect(autoGroupName(['阿伟', '张珊珊']), '阿伟、张珊珊的群聊');
  });

  test('三人及以上：前两名 + …', () {
    expect(autoGroupName(['阿伟', '张珊珊', '陈默']), '阿伟、张珊珊…的群聊');
    expect(autoGroupName(['A', 'B', 'C', 'D']), 'A、B…的群聊');
  });

  test('一人：A的群聊', () {
    expect(autoGroupName(['阿伟']), '阿伟的群聊');
  });
}
