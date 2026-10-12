import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/api/user_api.dart';

/// 群信息更新请求体构造纯函数单测（分片 4：群描述 groupDesc 接线）。
///
/// 钉住：groupDesc 传入时请求体携带该字段；为 null 时不出字段（不覆盖服务端）。
void main() {
  group('buildGroupUpdateBody', () {
    test('群描述接线：传 groupDesc 时请求体包含 groupDesc', () {
      final body = buildGroupUpdateBody(
        groupId: '9001',
        groupDesc: '一起学习 Flutter',
      );
      expect(body['groupId'], '9001');
      expect(body['groupDesc'], '一起学习 Flutter');
    });

    test('groupDesc 为 null 时请求体不含该字段', () {
      final body = buildGroupUpdateBody(groupId: '9001');
      expect(body.containsKey('groupDesc'), isFalse);
      expect(body.length, 1);
    });

    test('多字段组合：groupName + groupDesc 同时携带', () {
      final body = buildGroupUpdateBody(
        groupId: '9001',
        groupName: '新群名',
        groupDesc: '新描述',
      );
      expect(body['groupName'], '新群名');
      expect(body['groupDesc'], '新描述');
    });

    test('notice/groupAvatar 字段行为与既有逻辑一致', () {
      final body = buildGroupUpdateBody(
        groupId: '9001',
        notice: '公告',
        groupAvatar: 'http://a/b.png',
      );
      expect(body['notice'], '公告');
      expect(body['groupAvatar'], 'http://a/b.png');
      expect(body.containsKey('groupDesc'), isFalse);
    });
  });
}
