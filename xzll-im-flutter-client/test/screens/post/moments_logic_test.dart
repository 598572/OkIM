import 'dart:ui' show Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/screens/post/widgets/moments_logic.dart';

/// 朋友圈纯逻辑（片 3 照稿）：点赞墙文案复数、九宫格尺寸、我的动态过滤。
void main() {
  group('likeWallCaption / postLikeCaption', () {
    test('等 N 人觉得很赞：正常/边界', () {
      expect(likeWallCaption(1), '等 1 人觉得很赞');
      expect(likeWallCaption(24), '等 24 人觉得很赞');
      expect(likeWallCaption(0), '还没有人觉得很赞');
      expect(likeWallCaption(-3), '还没有人觉得很赞');
    });

    test('帖子点赞文案：正常/边界', () {
      expect(postLikeCaption(132), '132 人点赞');
      expect(postLikeCaption(1), '1 人点赞');
      expect(postLikeCaption(0), '暂时还没有人点赞');
    });
  });

  group('momentGridSide 微信级九宫格（§3.3，8px 间隔）', () {
    test('2 张：1 行 2 列方形', () {
      // 310 内容宽 2 张：(310-8)/2 = 151
      expect(momentGridSide(310, 2), 151);
    });

    test('3 张：1 行 3 列方形', () {
      // 310 内容宽 3 张：(310-16)/3 = 98
      expect(momentGridSide(310, 3), 98);
    });

    test('4-9 张：3 列网格折行', () {
      expect(momentGridSide(310, 4), 98);
      expect(momentGridSide(310, 9), 98);
      expect(momentGridSide(310, 7), 98);
    });

    test('1 张图不适用（走单图函数）→ 0', () {
      expect(momentGridSide(300, 1), 0);
    });

    test('边界：0 图或 0 宽返回 0；间隔过大不产生负数', () {
      expect(momentGridSide(300, 0), 0);
      expect(momentGridSide(0, 3), 0);
      expect(momentGridSide(2, 3), 0);
    });
  });

  group('momentSingleImageSize 单图（§3.3）', () {
    test('宽 = 内容宽 2/3，高 = max 300', () {
      final s = momentSingleImageSize(300);
      expect(s.width, closeTo(200, 0.001));
      expect(s.height, 300);
    });

    test('0 宽 → Size.zero', () {
      expect(momentSingleImageSize(0), Size.zero);
    });

    test('自定义 maxHeight', () {
      final s = momentSingleImageSize(330, maxHeight: 240);
      expect(s.width, closeTo(220, 0.001));
      expect(s.height, 240);
    });
  });

  group('filterMine 我的动态过滤', () {
    final posts = [
      Post(id: '1', userId: 'me', content: 'a', nickname: '我'),
      Post(id: '2', userId: 'other', content: 'b', nickname: '别人'),
      Post(id: '3', userId: 'me', content: 'c', nickname: '我'),
    ];

    test('仅保留当前用户的动态', () {
      final mine = filterMine(posts, 'me', userIdOf: (p) => p.userId);
      expect(mine.length, 2);
      expect(mine.every((p) => p.userId == 'me'), isTrue);
    });

    test('当前用户为空串/ null：不过滤（返回原列表）', () {
      expect(filterMine(posts, '', userIdOf: (p) => p.userId).length, 3);
      expect(filterMine(posts, null, userIdOf: (p) => p.userId).length, 3);
    });

    test('无匹配：返回空列表', () {
      expect(filterMine(posts, 'nobody', userIdOf: (p) => p.userId), isEmpty);
    });
  });

  group('feed 直显点赞/评论行（微信级）', () {
    test('likeRowCaption：昵称顿号拼接', () {
      expect(likeRowCaption(['林小风', '阿航'], 2), '林小风、阿航');
      expect(likeRowCaption(['张三'], 1), '张三');
    });

    test('likeRowCaption：likeUsers 空但 likeCount>0 → 等 N 人觉得很赞兜底', () {
      expect(likeRowCaption(const [], 5), '等 5 人觉得很赞');
    });

    test('likeRowCaption：两者皆空 → null 不渲染', () {
      expect(likeRowCaption(const [], 0), isNull);
      expect(likeRowCaption(const [], -1), isNull);
    });

    test('likeRowCaption：过滤空昵称', () {
      expect(likeRowCaption(['', '李四'], 2), '李四');
    });

    test('commentRowText：顶级评论 = 昵称：内容', () {
      const c = PostCommentSummary(nickname: '林小风', content: '拍得真好');
      expect(commentRowText(c), '林小风：拍得真好');
    });

    test('commentRowText：回复评论 = 昵称 回复 对象：内容', () {
      const c = PostCommentSummary(
        nickname: '阿航',
        content: '同感',
        replyToNickname: '林小风',
      );
      expect(commentRowText(c), '阿航 回复 林小风：同感');
    });

    test('commentRowText：昵称为空兜底「有人」；replyToNickname 空串走顶级', () {
      expect(commentRowText(const PostCommentSummary(content: 'hi')), '有人：hi');
      expect(
        commentRowText(
            const PostCommentSummary(nickname: 'A', content: 'x', replyToNickname: '')),
        'A：x',
      );
    });

    test('commentTailCaption：总数超展示条数才有「查看全部」', () {
      expect(commentTailCaption(7, 3), '查看全部 7 条评论 >');
      expect(commentTailCaption(3, 3), isNull);
      expect(commentTailCaption(2, 3), isNull);
    });
  });

  test('长按删除时长 = 480ms（照稿 setTimeout）', () {
    expect(momDeleteLongPress, const Duration(milliseconds: 480));
  });

  group('validateReplySubmit', () {
    test('空内容返回 null（调用方自行短路）', () {
      expect(
        validateReplySubmit(content: '  ', inReplyMode: false, replyToId: ''),
        isNull,
      );
    });

    test('发评论（非回复态）正常放行', () {
      expect(
        validateReplySubmit(content: 'hi', inReplyMode: false, replyToId: ''),
        isNull,
      );
    });

    test('回复态且 replyToId 非空正常放行', () {
      expect(
        validateReplySubmit(content: 'hi', inReplyMode: true, replyToId: 'c1'),
        isNull,
      );
    });

    test('回复态但 replyToId 为空：返回错误文案阻止提交', () {
      expect(
        validateReplySubmit(content: 'hi', inReplyMode: true, replyToId: ''),
        isNotNull,
      );
    });
  });
}
