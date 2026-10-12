import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/screens/post/post_list/post_list_controller.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

/// CH7W-054：朋友圈下拉刷新后内容重复显示。
/// 根因：触底第 2 页在途 → 下拉刷新重置 currentPage=1（refresh 的 loadPosts 被
/// isLoading 守卫吞掉）→ 在途第 2 页响应带着旧页码按「重置后语义」落盘
/// （currentPage==1 误判为刷新 → assignAll 整表替换/页码自增）→ 再次触底
/// 用被改写的页码重新请求同一页 → 同一条动态出现两遍。
/// 修复：世代号作废在途响应，刷新后旧响应直接丢弃。
class _MockSocialService extends Mock implements SocialService {}

void main() {
  Post p1() => Post(id: 'p1', userId: 'u1', content: '动态一', nickname: '张三');
  Post p2() => Post(id: 'p2', userId: 'u1', content: '动态二', nickname: '张三');
  Post p3() => Post(id: 'p3', userId: 'u2', content: '动态三', nickname: '李四');

  ApiResponse<Map<String, dynamic>> page(List<Post> records) =>
      ApiResponse.success({
        'records': records.map((e) => e.toJson()).toList(),
        'total': records.length,
      });

  test('第2页在途时下拉刷新：刷新真实发出、在途响应被丢弃、列表不丢不重', () async {
    final m = _MockSocialService();
    final c = PostListController(service: m);

    // 第 1 页立即返回；第 2 页挂起（模拟在途）
    final page1c = Completer<ApiResponse<Map<String, dynamic>>>();
    when(() => m.getPostList(circleId: any(named: 'circleId'), page: 1))
        .thenAnswer((_) => page1c.future);
    final page2c = Completer<ApiResponse<Map<String, dynamic>>>();
    when(() => m.getPostList(circleId: any(named: 'circleId'), page: 2))
        .thenAnswer((_) => page2c.future);

    // 首屏：第 1 页完成
    final f1 = c.loadPosts();
    page1c.complete(page([p1(), p2()]));
    await f1;
    expect(c.posts.length, 2);
    expect(c.currentPage.value, 2);

    // 触底：第 2 页请求在途
    final f2 = c.loadPosts();
    expect(c.isLoading.value, isTrue, reason: '第2页请求必须在途');

    // 下拉刷新：修复后必须真的发出新的第 1 页请求
    // （CH7W-054 残余：原先被 isLoading 守卫吞掉，刷新零落地 → 下次触底丢页）
    final page1Refresh = Completer<ApiResponse<Map<String, dynamic>>>();
    when(() => m.getPostList(circleId: any(named: 'circleId'), page: 1))
        .thenAnswer((_) => page1Refresh.future);
    final rf = c.refresh();
    await Future.delayed(Duration.zero);
    expect(c.isLoading.value, isTrue, reason: '刷新请求必须在途（原先 refresh 什么都不发）');

    page1Refresh.complete(page([p1(), p2()]));
    await rf;
    expect(c.posts.length, 2, reason: '刷新落地第 1 页，不丢不重');
    expect(c.currentPage.value, 2, reason: '刷新落地后页码正常推进');

    // 在途第 2 页响应到达 → 仍必须丢弃（gen 不匹配）
    page2c.complete(page([p3()]));
    await f2;

    expect(c.posts.map((e) => e.id), isNot(contains('p3')),
        reason: '在途第2页数据不得落盘');
    expect(c.posts.length, 2);
    expect(c.currentPage.value, 2, reason: '过期响应不得改写页码');

    // 再次触底 → 正常追加第 2 页（不再是「page=1 整表替换」）
    when(() => m.getPostList(circleId: any(named: 'circleId'), page: 2))
        .thenAnswer((_) async => page([p3()]));
    await c.loadPosts();

    expect(c.posts.map((e) => e.id).toSet().length, c.posts.length,
        reason: '列表不得出现重复动态');
    expect(c.posts.length, 3);
    expect(c.currentPage.value, 3);

    c.onClose();
  });

  test('正常串行：第2页加载成功追加、页码推进，不受影响', () async {
    final m = _MockSocialService();
    final c = PostListController(service: m);

    when(() => m.getPostList(circleId: any(named: 'circleId'), page: 1))
        .thenAnswer((_) async => page([p1()]));
    when(() => m.getPostList(circleId: any(named: 'circleId'), page: 2))
        .thenAnswer((_) async => page([p2(), p3()]));

    await c.loadPosts();
    expect(c.posts.length, 1);
    expect(c.currentPage.value, 2);

    await c.loadPosts();
    expect(c.posts.length, 3);
    expect(c.currentPage.value, 3);
    expect(c.posts.map((e) => e.id).toSet().length, 3);

    c.onClose();
  });
}
