import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/social/comment.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/models/social/post_like.dart';
import 'package:xzll_im_flutter_client/screens/post/post_detail/post_detail_controller.dart';
import 'package:xzll_im_flutter_client/screens/post/post_detail/post_detail_view.dart';

/// 朋友圈详情（微信级 §3.4）：
/// 头部/正文/九宫格 → 点赞墙（真实 likers）→ 评论楼层（A 回复 B）→ sticky 评论栏。
/// 用 stub controller 跳过网络（loadDetail 真实 HTTP 在 fake zone 时序不稳），
/// 钉 UI 渲染 + 回复模式 + 无红屏。
class _StubDetailController extends PostDetailController {
  @override
  // ignore: must_call_super
  void onInit() {} // 跳过网络加载，测试手动注入数据
}

void main() {
  late PostDetailController c;

  setUp(() {
    Get.reset();
    c = Get.put<PostDetailController>(_StubDetailController());
  });
  tearDown(() => Get.reset());

  Future<void> pumpDetail(WidgetTester tester) async {
    await tester.pumpWidget(const GetMaterialApp(home: PostDetailView()));
    await tester.pump();
  }

  testWidgets('post 为 null → 空态「内容不存在或已删除」，无红屏', (tester) async {
    await pumpDetail(tester);
    c.isLoading.value = false;
    await tester.pump();

    expect(find.text('内容不存在或已删除'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('注入数据：昵称/正文/点赞墙/评论楼层渲染，无红屏', (tester) async {
    await pumpDetail(tester);

    c.post(Post(
      id: 'p1',
      userId: 'u1',
      content: '海边日落',
      nickname: '林小风',
      likeCount: 3,
      commentCount: 1,
    ));
    c.likers.addAll([
      PostLike(userId: 'u1', nickname: '林小风', avatar: 's/avatar1'),
      PostLike(userId: 'u2', nickname: '阿航', avatar: 's/avatar2'),
    ]);
    c.comments.add(Comment(
      id: 'c1',
      postId: 'p1',
      userId: 'u2',
      nickname: '阿航',
      content: '拍得真好',
    ));
    await tester.pump();

    expect(find.text('林小风'), findsWidgets); // 头部昵称 + 点赞墙名字
    expect(find.text('海边日落'), findsOneWidget);
    expect(find.text('林小风、阿航'), findsOneWidget);
    expect(find.text('等 3 人觉得很赞'), findsOneWidget);
    expect(find.textContaining('阿航：拍得真好'), findsOneWidget);
    expect(find.text('评论…'), findsOneWidget); // 非回复模式默认 hint
    expect(tester.takeException(), isNull);
  });

  testWidgets('回复楼层：replyToNickname 非空 → 「A 回复 B：内容」', (tester) async {
    await pumpDetail(tester);

    c.post(Post(id: 'p1', userId: 'u1', content: 'x', nickname: '林小风'));
    c.comments.add(Comment(
      id: 'c1',
      postId: 'p1',
      userId: 'u2',
      nickname: '阿航',
      content: '谢谢夸奖',
      parentId: 'c0',
      replyToUserId: 'u1',
      replyToNickname: '林小风',
    ));
    await tester.pump();

    expect(find.textContaining('阿航 回复 林小风：谢谢夸奖'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点评论进入回复模式：状态 + 输入框「回复 @B」', (tester) async {
    await pumpDetail(tester);

    final comment = Comment(
      id: 'c1',
      postId: 'p1',
      userId: 'u2',
      nickname: '阿航',
      content: '走一个',
    );
    c.comments.add(comment);
    c.post(Post(id: 'p1', userId: 'u1', content: 'x', nickname: '林小风'));
    await tester.pump();

    // 模拟点击评论行 → 回复模式
    c.setReplyTo(comment);
    await tester.pump();

    expect(c.replyToId.value, 'c1');
    expect(c.replyToUserId.value, 'u2');
    expect(c.replyToNickname.value, '阿航');
    // 回复态：「回复 @阿航」出现两处（输入栏上方 chip + 输入框 hint）
    expect(find.text('回复 @阿航'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('提交空评论：不请求、不退出回复模式', (tester) async {
    await pumpDetail(tester);
    c.setReplyTo(Comment(
      id: 'c1',
      postId: 'p1',
      userId: 'u2',
      nickname: '阿航',
      content: 'x',
    ));
    c.post(Post(id: 'p1', userId: 'u1', content: 'x', nickname: '林小风'));
    await tester.pump();

    await c.submitComment();
    expect(c.replyToId.value, 'c1', reason: '空内容不发送，回复模式保留');
    expect(tester.takeException(), isNull);
  });
}
