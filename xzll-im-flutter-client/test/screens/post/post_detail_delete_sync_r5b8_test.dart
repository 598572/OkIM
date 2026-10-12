import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/screens/post/post_list/post_list_controller.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

/// CH7W-095：动态详情页删除成功后（详情页 pop(result: true)），
/// 「我的动态」列表必须按 postId 乐观移除该条目——与列表长按删除
/// （CH7W-045 deleteAt 乐观移除）行为一致，不再残留到下拉刷新。
class _MockSocialService extends Mock implements SocialService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Post p(String id) =>
      Post(id: id, userId: 'u1', content: '动态$id', nickname: '张三');

  group('CH7W-095 详情页删除同步列表', () {
    test('onDetailDeleted：按 postId 移除，其余条目不受影响', () {
      final m = _MockSocialService();
      final c = PostListController(service: m);
      c.posts.addAll([p('p1'), p('p2'), p('p3')]);

      c.onDetailDeleted('p2');

      expect(
        c.posts.map((e) => e.id),
        ['p1', 'p3'],
        reason: '被删除的 p2 必须即时移除，其余条目原样保留',
      );
      c.onClose();
    });

    test('onDetailDeleted：postId 不在列表中时安全 no-op', () {
      final m = _MockSocialService();
      final c = PostListController(service: m);
      c.posts.addAll([p('p1')]);

      c.onDetailDeleted('ghost');

      expect(c.posts.map((e) => e.id), ['p1'], reason: '列表不变，不崩溃');
      c.onClose();
    });
  });
}
