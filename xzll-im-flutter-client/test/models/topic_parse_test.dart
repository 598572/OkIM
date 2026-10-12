import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/social/topic.dart';

/// PP-008：话题字段契约修复回归——服务端 SocialTopic 用 title，客户端读 name 导致话题卡名称恒空白。
/// 修复口径：fromJson 优先读 name（老数据兜底），缺失时读 title，两者皆无时为空串。
void main() {
  group('Topic.fromJson PP-008 字段契约', () {
    test('服务端 title 字段应映射到 name（现状恒空白，先失败）', () {
      final topic = Topic.fromJson({'id': 1, 'title': '科技', 'postCount': 3});
      expect(topic.name, '科技');
    });

    test('同时含 name 与 title 时 name 优先（不破坏老数据兼容）', () {
      final topic = Topic.fromJson({
        'id': 1,
        'name': '科技',
        'title': 'OLD',
        'postCount': 3,
      });
      expect(topic.name, '科技');
    });

    test('两者皆无时 name 为空串（不抛异常）', () {
      final topic = Topic.fromJson({'id': 1});
      expect(topic.name, '');
    });
  });
}
