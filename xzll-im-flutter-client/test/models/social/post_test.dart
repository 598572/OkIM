import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';

/// Post 模型纯逻辑单测：mediaUrls 解析（JSON 数组字符串/普通串/坏串）+ copyWith。
void main() {
  group('Post.fromJson mediaUrls 解析', () {
    test('服务端 JSON 数组字符串（元素是完整 URL）逐元素展开', () {
      final post = Post.fromJson({
        'id': 'p1',
        'mediaUrls': '["http://a.com/1.png","http://a.com/2.png"]',
      });
      expect(post.mediaUrls, ['http://a.com/1.png', 'http://a.com/2.png']);
    });

    test('已是 List 直接逐元素 toString', () {
      final post = Post.fromJson({
        'id': 'p1',
        'mediaUrls': ['http://a.com/1.png'],
      });
      expect(post.mediaUrls, ['http://a.com/1.png']);
    });

    test('旧数据逗号分隔串按逗号拆分', () {
      final post = Post.fromJson({
        'id': 'p1',
        'mediaUrls': 'http://a.com/1.png,http://a.com/2.png',
      });
      expect(post.mediaUrls, ['http://a.com/1.png', 'http://a.com/2.png']);
    });

    test('坏串（非 JSON 非逗号）原样保留不崩溃', () {
      final post = Post.fromJson({'id': 'p1', 'mediaUrls': 'broken'});
      expect(post.mediaUrls, ['broken']);
    });

    test('JSON 对象字符串（非数组）退回 split 兜底', () {
      final post = Post.fromJson({'id': 'p1', 'mediaUrls': '{"a":1}'});
      expect(post.mediaUrls, ['{"a":1}']);
    });

    test('空串/null 返回空列表', () {
      expect(Post.fromJson({'id': 'p1', 'mediaUrls': ''}).mediaUrls, isEmpty);
      expect(Post.fromJson({'id': 'p1'}).mediaUrls, isEmpty);
    });
  });

  group('Post.copyWith', () {
    final base = Post.fromJson({
      'id': 'p1',
      'userId': 'u1',
      'content': 'hello',
      'nickname': 'n1',
      'likeCount': 3,
    });

    test('只改指定字段，其余字段原样保留', () {
      final liked = base.copyWith(likeCount: 4, isLiked: true);
      expect(liked.id, 'p1');
      expect(liked.userId, 'u1');
      expect(liked.content, 'hello');
      expect(liked.nickname, 'n1');
      expect(liked.likeCount, 4);
      expect(liked.isLiked, isTrue);
      // 原对象不可变
      expect(base.likeCount, 3);
      expect(base.isLiked, isFalse);
    });

    test('不传参数返回等值副本', () {
      final copy = base.copyWith();
      expect(copy.id, base.id);
      expect(copy.likeCount, base.likeCount);
    });
  });

  group('Post.fromJson likeUsers/comments（feed 直显）', () {
    test('likeUsers/comments 完整解析', () {
      final post = Post.fromJson({
        'id': 'p1',
        'likeUsers': ['林小风', '阿航'],
        'comments': [
          {
            'userId': 'u1',
            'nickname': '林小风',
            'content': '拍得真好',
            'replyToNickname': null,
          },
          {
            'userId': 'u2',
            'nickname': '阿航',
            'content': '同感',
            'replyToNickname': '林小风',
          },
        ],
      });
      expect(post.likeUsers, ['林小风', '阿航']);
      expect(post.comments.length, 2);
      expect(post.comments[0].replyToNickname, isNull);
      expect(post.comments[1].replyToNickname, '林小风');
      expect(post.comments[1].nickname, '阿航');
    });

    test('字段缺失默认空列表（null 安全）', () {
      final post = Post.fromJson({'id': 'p1'});
      expect(post.likeUsers, isEmpty);
      expect(post.comments, isEmpty);
    });

    test('copyWith 带上 likeUsers/comments', () {
      final base = Post.fromJson({'id': 'p1'});
      const c = PostCommentSummary(nickname: 'A', content: 'x');
      final copy = base.copyWith(
        likeUsers: ['A'],
        comments: [c],
      );
      expect(copy.likeUsers, ['A']);
      expect(copy.comments, [c]);
      expect(base.likeUsers, isEmpty);
      expect(base.comments, isEmpty);
    });
  });

  group('PostCommentSummary.avatar（ch7 修复：feed 评论行头像）', () {
    test('fromJson 解析 avatar 字段', () {
      final post = Post.fromJson({
        'id': 'p1',
        'comments': [
          {'nickname': 'A', 'content': 'hi', 'avatar': 'avatar/2026/a.png'},
          {'nickname': 'B', 'content': 'yo'},
        ],
      });
      expect(post.comments.first.avatar, 'avatar/2026/a.png');
      expect(post.comments.last.avatar, isNull);
    });

    test('copyWith 联动 avatar（不传保留原值）', () {
      const c = PostCommentSummary(nickname: 'A', content: 'hi', avatar: 'a.png');
      expect(c.copyWith(content: 'x').avatar, 'a.png');
      expect(c.copyWith(avatar: 'b.png').avatar, 'b.png');
      expect(c.copyWith(avatar: 'b.png').content, 'hi');
    });
  });

  group('Post.fromJson visibility（moments-visibility：0 好友/1 公开/2 仅自己）', () {
    test('解析 visibility=2 仅自己可见，isPrivate 为 true', () {
      final post = Post.fromJson({'id': 'p1', 'visibility': 2});
      expect(post.visibility, 2);
      expect(post.isPrivate, isTrue);
    });

    test('缺失默认 0（仅好友可见），isPrivate 为 false', () {
      final post = Post.fromJson({'id': 'p1'});
      expect(post.visibility, 0);
      expect(post.isPrivate, isFalse);
    });

    test('字符串数字正常解析，未知/坏值按 0 兜底不崩（旧数据兼容）', () {
      expect(Post.fromJson({'id': 'p1', 'visibility': '1'}).visibility, 1);
      expect(Post.fromJson({'id': 'p1', 'visibility': 99}).visibility, 0);
      expect(Post.fromJson({'id': 'p1', 'visibility': 'abc'}).visibility, 0);
      expect(Post.fromJson({'id': 'p1', 'visibility': null}).visibility, 0);
    });

    test('copyWith 联动 visibility', () {
      final base = Post.fromJson({'id': 'p1'});
      expect(base.copyWith(visibility: 2).visibility, 2);
      expect(base.copyWith(visibility: 2).isPrivate, isTrue);
      expect(base.copyWith().visibility, 0);
    });

    test('PostVisibility.label 三档文案', () {
      expect(PostVisibility.label(0), '仅好友可见');
      expect(PostVisibility.label(1), '公开');
      expect(PostVisibility.label(2), '仅自己可见');
      expect(PostVisibility.label(99), '仅好友可见', reason: '未知档位兜底默认文案');
    });
  });
}
