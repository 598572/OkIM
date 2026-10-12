import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/request/social/create_comment_request.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/models/social/post_like.dart';
import 'package:xzll_im_flutter_client/screens/post/post_detail/post_detail_controller.dart';
import 'package:xzll_im_flutter_client/screens/post/post_list/post_list_controller.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

/// PP-085：点赞 / 评论连点无防抖。
///
/// 「赞」和「发送」都是裸 `_BarBtn(onTap:)`，无在途态；两个 controller 的方法
/// 也没有任何 in-flight 守卫。本项目实测网关延迟在秒级，用户「点一下没反应 → 再点」
/// 是常态。两处后果不同：
/// - **评论**：服务端 `PostServiceImpl.addComment` 是**裸 insert、无幂等** →
///   连点两次 = social_comment 落两条重复记录、commentCount +2（数据缺陷）。
/// - **点赞**：服务端是 `toggleLike`（真切换）→ 连点两次净零，
///   且期间 UI 毫无变化，用户以为没点上（反馈缺陷）。
class _MockSocialService extends Mock implements SocialService {}

class _FakeCreateCommentRequest extends Fake implements CreateCommentRequest {}

void main() {
  // OkToast.showToast 走 WidgetsBinding.instance.rootElement；纯 Dart 测试下会抛。
  // 起 binding 后无 widget 树 → rootElement 为 null → toast 安全早退。
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => registerFallbackValue(_FakeCreateCommentRequest()));

  Post p1() => Post(id: 'p1', userId: 'u1', content: '动态一', nickname: '张三');

  ApiResponse<Map<String, dynamic>> emptyPage() => ApiResponse.success({
    'records': <dynamic>[],
    'total': 0,
  });

  group('PP-085 动态详情：评论连点', () {
    test('发送在途时再点发送 → 只提交一条评论（服务端无幂等，连点会落重复记录）', () async {
      final m = _MockSocialService();
      final c = PostDetailController(service: m);
      c.post(p1());
      c.commentController.text = '说得对';

      final gate = Completer<ApiResponse<dynamic>>();
      var submitCount = 0;
      when(() => m.commentPost(any())).thenAnswer((_) {
        submitCount++;
        return gate.future;
      });
      when(() => m.getComments(any(), page: any(named: 'page')))
          .thenAnswer((_) async => emptyPage());

      final first = c.submitComment();
      final second = c.submitComment(); // 用户以为没点上，又点了一次

      gate.complete(ApiResponse.success(1));
      await Future.wait([first, second]);

      expect(
        submitCount,
        1,
        reason: 'PP-085：在途期间的重复提交必须被拦下——服务端 addComment 无幂等，会落两条重复评论',
      );
      c.onClose();
    });

    test('提交完成后再发一条 → 守卫不粘滞，能正常发出', () async {
      final m = _MockSocialService();
      final c = PostDetailController(service: m);
      c.post(p1());

      var submitCount = 0;
      when(() => m.commentPost(any())).thenAnswer((_) async {
        submitCount++;
        return ApiResponse.success(1);
      });
      when(() => m.getComments(any(), page: any(named: 'page')))
          .thenAnswer((_) async => emptyPage());

      c.commentController.text = '第一条';
      await c.submitComment();
      c.commentController.text = '第二条';
      await c.submitComment();

      expect(submitCount, 2, reason: '守卫只挡在途期间的重入，不得把后续正常提交也挡掉');
      c.onClose();
    });
  });

  group('PP-085 动态详情：点赞连点', () {
    test('点赞在途时再点 → 只发一次 likePost（toggle 端点，连点会来回抵消）', () async {
      final m = _MockSocialService();
      final c = PostDetailController(service: m);
      c.post(p1());

      final gate = Completer<ApiResponse<bool>>();
      var likeCount = 0;
      when(() => m.likePost(any())).thenAnswer((_) {
        likeCount++;
        return gate.future;
      });
      // PP-016 起 toggleLike 成功后会拉点赞墙，需给 stub
      when(() => m.getPostLikes(any()))
          .thenAnswer((_) async => ApiResponse.success(<PostLike>[]));

      final first = c.toggleLike();
      final second = c.toggleLike(); // 连点

      gate.complete(ApiResponse.success(true));
      await Future.wait([first, second]);

      expect(
        likeCount,
        1,
        reason: 'PP-085：服务端是 toggleLike，连点两次等于点赞后立刻取消，用户看到的是「点了没反应」',
      );
      c.onClose();
    });
  });

  group('PP-085 动态列表：点赞连点', () {
    test('在途时对同一条再点赞 → 只发一次 likePost', () async {
      final m = _MockSocialService();
      final c = PostListController(service: m);
      c.posts.add(p1());

      final gate = Completer<ApiResponse<bool>>();
      var likeCount = 0;
      when(() => m.likePost(any())).thenAnswer((_) {
        likeCount++;
        return gate.future;
      });

      final first = c.likePost(0);
      final second = c.likePost(0); // 连点

      gate.complete(ApiResponse.success(true));
      await Future.wait([first, second]);

      expect(likeCount, 1, reason: 'PP-085：列表卡片点赞同样需要防连点');
      c.onClose();
    });

    test('在途结束后可再次点赞（守卫不粘滞）', () async {
      final m = _MockSocialService();
      final c = PostListController(service: m);
      c.posts.add(p1());

      var likeCount = 0;
      when(() => m.likePost(any())).thenAnswer((_) async {
        likeCount++;
        return ApiResponse.success(true);
      });

      await c.likePost(0);
      await c.likePost(0); // 取消点赞（合法操作，必须放行）

      expect(likeCount, 2, reason: '点赞→取消点赞是正常的两次操作，不得被守卫误挡');
      c.onClose();
    });
  });
}
