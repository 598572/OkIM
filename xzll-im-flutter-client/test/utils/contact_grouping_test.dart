import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/friend.dart';
import 'package:xzll_im_flutter_client/utils/contact_grouping.dart';

Friend f(String id, String name,
    {String? remark, bool blocked = false}) {
  return Friend(
    friendId: id,
    friendName: name,
    remark: remark,
    blackFlag: blocked,
  );
}

void main() {
  group('filterFriends 搜索过滤', () {
    test('空关键词返回全量', () {
      final friends = [f('u1', '阿伟'), f('u2', '白小满')];
      expect(filterFriends(friends, ''), friends);
      expect(filterFriends(friends, '   '), friends);
    });

    test('按展示名匹配（含备注优先展示）', () {
      final friends = [
        f('u1', '白小满'),
        f('u2', '林小风', remark: '风哥'),
      ];
      expect(filterFriends(friends, '小风'), [friends[1]]);
      // 备注词命中
      expect(filterFriends(friends, '风哥'), [friends[1]]);
    });

    test('按好友 ID 与原昵称匹配、大小写不敏感', () {
      final friends = [
        f('uABC', '张三'),
        f('u2', '李四'),
      ];
      expect(filterFriends(friends, 'uabc'), [friends[0]]);
    });

    test('无命中返回空列表', () {
      expect(filterFriends([f('u1', '张三')], '不存在的词'), isEmpty);
    });
  });

  group('groupFriendsByLetter 字母分组', () {
    test('A-Z 分组按字母序、组内按拼音排序', () {
      final grouped = groupFriendsByLetter([
        f('u1', 'Chen'),
        f('u2', 'Amy'),
        f('u3', 'Bob'),
        f('u4', 'Alice'),
      ]);
      expect(grouped.keys.toList(), ['A', 'B', 'C']);
      expect(grouped['A']!.map((x) => x.friendId).toList(), ['u4', 'u2']);
    });

    test('中文按拼音首字母归 A-Z 组（CH7W-037：不再全挤「中」）', () {
      final grouped = groupFriendsByLetter([
        f('u1', '张三'),
        f('u2', '李四'),
        f('u3', '王五'),
        f('u4', 'Bob'),
        f('u5', '9号'),
      ]);
      expect(grouped.keys.toList(), ['B', 'L', 'W', 'Z', '#']);
      expect(grouped['Z']!.map((x) => x.friendId).toList(), ['u1']);
      expect(grouped['L']!.map((x) => x.friendId).toList(), ['u2']);
      expect(grouped['W']!.map((x) => x.friendId).toList(), ['u3']);
    });

    test('中英文混排各归其拼音组', () {
      final grouped = groupFriendsByLetter([
        f('u1', '张三'),
        f('u2', 'Bob'),
        f('u3', '阿伟'),
      ]);
      expect(grouped.keys.toList(), ['A', 'B', 'Z']);
      expect(grouped['A']!.map((x) => x.friendId).toList(), ['u3']);
    });

    test('组内中文按拼音序排列（张安 zhangan < 张三 zhangsan）', () {
      final grouped = groupFriendsByLetter([
        f('u1', '张三'),
        f('u2', '张安'),
      ]);
      expect(grouped['Z']!.map((x) => x.friendId).toList(), ['u2', 'u1']);
    });

    test('空列表返回空分组', () {
      expect(groupFriendsByLetter([]), isEmpty);
    });

    test('空名归「#」兜底', () {
      final grouped = groupFriendsByLetter([f('u1', '')]);
      expect(grouped.keys.single, '#');
    });
  });

  group('firstLetterOf', () {
    test('小写字母归大写', () => expect(firstLetterOf('amy'), 'A'));
    test('中文按拼音首字母（CH7W-037）', () {
      expect(firstLetterOf('张三'), 'Z');
      expect(firstLetterOf('李四'), 'L');
      expect(firstLetterOf('阿伟'), 'A');
    });
    test('数字/符号归 #', () {
      expect(firstLetterOf('123'), '#');
      expect(firstLetterOf(''), '#');
    });
  });
}
