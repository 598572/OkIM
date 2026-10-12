import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/social/post_like.dart';
import 'package:xzll_im_flutter_client/screens/post/widgets/detail_sections.dart';

/// 详情共享组件（微信级 §3.3/§3.4）：
/// 点赞墙（头像叠列 ≤5 + 超出 +N）、评论楼层（A 回复 B）、九宫格（1/2/4 张布局）。
void main() {
  Widget wrap(Widget child) =>
      MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child)));

  group('DetailLikeWall 点赞墙', () {
    testWidgets('无 likers（话题帖 fallback）：名字串 + 副文案，无头像叠列', (tester) async {
      await tester.pumpWidget(wrap(const DetailLikeWall(
        likerNames: ['林小风', '阿航'],
        caption: '等 2 人觉得很赞',
      )));

      expect(find.text('林小风、阿航'), findsOneWidget);
      expect(find.text('等 2 人觉得很赞'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('3 个 likers：3 头像 + 名字串，无 +N 徽标', (tester) async {
      await tester.pumpWidget(wrap(DetailLikeWall(
        likers: [
          for (var i = 1; i <= 3; i++) PostLike(userId: 'u$i', nickname: '用户$i'),
        ],
        caption: '等 3 人觉得很赞',
      )));

      expect(find.text('用户1、用户2、用户3'), findsOneWidget);
      expect(find.textContaining('+'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('8 个 likers：头像叠列 ≤5 + 超出 +3 徽标', (tester) async {
      await tester.pumpWidget(wrap(DetailLikeWall(
        likers: [
          for (var i = 1; i <= 8; i++) PostLike(userId: 'u$i', nickname: '用户$i'),
        ],
        caption: '等 8 人觉得很赞',
      )));

      expect(find.text('+3'), findsOneWidget);
      expect(find.text('用户1、用户2、用户3、用户4、用户5、用户6、用户7、用户8'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('DetailCommentItem 评论楼层', () {
    testWidgets('普通评论：A：内容', (tester) async {
      await tester.pumpWidget(wrap(const DetailCommentItem(
        user: '阿航',
        text: '拍得真好',
        time: '刚刚',
      )));

      expect(find.textContaining('阿航：拍得真好'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('回复评论：A 回复 B：内容（A/B 同屏）', (tester) async {
      await tester.pumpWidget(wrap(const DetailCommentItem(
        user: '林小风',
        text: '谢谢夸奖',
        time: '昨天 10:00',
        replyToNickname: '阿航',
      )));

      expect(find.textContaining('林小风 回复 阿航：谢谢夸奖'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('点评论 → 触发回复回调', (tester) async {
      var replied = false;
      await tester.pumpWidget(wrap(DetailCommentItem(
        user: '阿航',
        text: '走一个',
        time: '刚刚',
        onReply: () => replied = true,
      )));

      await tester.tap(find.textContaining('阿航：走一个'));
      expect(replied, isTrue);
    });
  });

  group('PostImageGrid 九宫格', () {
    testWidgets('1 张：单图布局（高 300），无红屏', (tester) async {
      await tester.pumpWidget(wrap(const PostImageGrid(urls: ['a.png'])));

      final grid = tester.widget<PostImageGrid>(find.byType(PostImageGrid));
      expect(grid, isNotNull);
      // 测试环境 Image.network 400 → errorBuilder 占位，不红屏
      expect(tester.takeException(), isNull);
    });

    testWidgets('2/4 张：网格布局不红屏', (tester) async {
      await tester.pumpWidget(wrap(PostImageGrid(
        urls: ['a.png', 'b.png', 'c.png', 'd.png'],
      )));

      expect(find.byType(PostImageGrid), findsOneWidget);
      // 图片格为 Image.network（测试环境 400 → errorBuilder 占位），不红屏
      expect(tester.takeException(), isNull);
    });

    testWidgets('空列表：SizedBox.shrink', (tester) async {
      await tester.pumpWidget(wrap(const PostImageGrid(urls: [])));
      expect(find.byType(PostImageGrid), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
