import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/screens/post/post_list/post_list_controller.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

/// PP-088：await 前算好的下标，await 后照用。
///
/// `likePost(index)` 在 `await likePost` **之前**拿到下标，响应回来直接
/// `posts[index] = post.copyWith(...)`。而这段时间列表可以被改动：
/// - 长按删除（`deleteAt` 乐观 `posts.removeAt`）→ 后续下标**整体前移**；
/// - 下拉刷新（`refresh` → `loadPosts` 末尾 `assignAll` 整表替换）→ 新动态插到最前，
///   下标含义全变。
/// 结果：点赞状态/计数翻到了**另一条动态**头上，列表缩短到不足 index 时还会越界。
class _MockSocialService extends Mock implements SocialService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Post p(String id) =>
      Post(id: id, userId: 'u1', content: '动态$id', nickname: '张三');

  group('PP-088 列表点赞按 id 写回', () {
    test('点赞在途时前一条被删除（下标前移）→ 只能写回被点赞的那条', () async {
      final m = _MockSocialService();
      final c = PostListController(service: m);
      c.posts.addAll([p('p1'), p('p2'), p('p3')]);

      final gate = Completer<ApiResponse<bool>>();
      when(() => m.likePost('p2')).thenAnswer((_) => gate.future);

      final f = c.likePost(1); // 点赞 p2（此刻下标 1）
      c.posts.removeAt(0); // 期间 p1 被删 → p2 变下标 0，下标 1 成了 p3

      gate.complete(ApiResponse.success(true));
      await f;

      expect(
        c.posts.firstWhere((e) => e.id == 'p2').isLiked,
        isTrue,
        reason: 'PP-088：点赞的是 p2，状态必须落在 p2 上',
      );
      expect(
        c.posts.firstWhere((e) => e.id == 'p3').isLiked,
        isFalse,
        reason: 'PP-088：原代码按旧下标写，会把赞翻到 p3 头上',
      );
      c.onClose();
    });

    test('点赞在途时列表缩短到不足 index → 不越界', () async {
      final m = _MockSocialService();
      final c = PostListController(service: m);
      c.posts.addAll([p('p1'), p('p2'), p('p3')]);

      final gate = Completer<ApiResponse<bool>>();
      when(() => m.likePost('p3')).thenAnswer((_) => gate.future);

      final f = c.likePost(2); // 点赞 p3（下标 2）
      c.posts.removeRange(0, 3); // 期间列表被清空

      gate.complete(ApiResponse.success(true));
      await f; // 修复前 posts[2] 越界抛 RangeError

      expect(c.posts, isEmpty);
      c.onClose();
    });
  });
}
