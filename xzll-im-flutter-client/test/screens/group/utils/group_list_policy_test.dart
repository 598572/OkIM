import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/group/utils/group_list_policy.dart';

/// 群列表页纯函数单测（分片 4：搜索过滤 / 置顶合并 / 置顶排序 / chatId 拼接）。
///
/// 全部零 GetX/IO 依赖，输入由调用方注入。
void main() {
  Map<String, dynamic> mkGroup(String id, String name) => {
    'groupId': id,
    'groupName': name,
    'currentCount': 3,
  };

  group('GroupListPolicy.buildGroupChatId', () {
    test('拼接为 100-2-{groupId}（与跳转群信息页的会话 chatId 一致）', () {
      expect(GroupListPolicy.buildGroupChatId('9001'), '100-2-9001');
    });
  });

  group('GroupListPolicy.filterGroupsByKeyword', () {
    final groups = [
      mkGroup('9001', '技术交流群'),
      mkGroup('9002', '摸鱼俱乐部'),
      mkGroup('9003', 'TECH 周末局'),
    ];

    test('空关键词/纯空格返回全部', () {
      expect(GroupListPolicy.filterGroupsByKeyword(groups, ''), hasLength(3));
      expect(
        GroupListPolicy.filterGroupsByKeyword(groups, '   '),
        hasLength(3),
      );
    });

    test('按群名包含匹配且忽略大小写', () {
      final result = GroupListPolicy.filterGroupsByKeyword(groups, 'tech');
      expect(result, hasLength(1));
      expect(result.single['groupId'], '9003');
    });

    test('无匹配返回空列表', () {
      expect(GroupListPolicy.filterGroupsByKeyword(groups, '不存在'), isEmpty);
    });

    test('群名缺失兜底为空串，不抛异常', () {
      final result = GroupListPolicy.filterGroupsByKeyword([
        <String, dynamic>{'groupId': '9001'},
      ], '任何');
      expect(result, isEmpty);
    });
  });

  group('GroupListPolicy.mergePinnedFlag', () {
    final groups = [mkGroup('9001', 'A群'), mkGroup('9002', 'B群')];

    test('命中置顶会话打 isPinned=true，未命中为 false', () {
      final merged = GroupListPolicy.mergePinnedFlag(groups, {'100-2-9002'});
      expect(merged[0]['isPinned'], false);
      expect(merged[1]['isPinned'], true);
    });

    test('保留原有字段不丢失', () {
      final merged = GroupListPolicy.mergePinnedFlag(groups, <String>{});
      expect(merged[0]['groupName'], 'A群');
      expect(merged[0]['currentCount'], 3);
    });
  });

  group('GroupListPolicy.sortPinnedFirst', () {
    test('置顶群排前，非置顶保持原相对顺序（稳定分区）', () {
      final result = GroupListPolicy.sortPinnedFirst([
        {...mkGroup('9001', 'A'), 'isPinned': false},
        {...mkGroup('9002', 'B'), 'isPinned': true},
        {...mkGroup('9003', 'C'), 'isPinned': false},
        {...mkGroup('9004', 'D'), 'isPinned': true},
      ]);
      expect(result.map((g) => g['groupId']).toList(), [
        '9002',
        '9004',
        '9001',
        '9003',
      ]);
    });

    test('无 isPinned 字段按非置顶处理', () {
      final result = GroupListPolicy.sortPinnedFirst([mkGroup('9001', 'A')]);
      expect(result, hasLength(1));
    });
  });

  group('GroupListPolicy.ownedGroupsOf', () {
    test('只保留 ownerId 命中当前用户的群', () {
      final groups = [
        {...mkGroup('9001', 'A'), 'ownerId': 'u1'},
        {...mkGroup('9002', 'B'), 'ownerId': 'u2'},
        {...mkGroup('9003', 'C'), 'ownerId': 'u1'},
        mkGroup('9004', 'D'), // 无 ownerId 字段
      ];
      final owned = GroupListPolicy.ownedGroupsOf(groups, 'u1');
      expect(owned.map((g) => g['groupId']).toList(), ['9001', '9003']);
    });

    test('空 userId / 空列表返回空', () {
      expect(GroupListPolicy.ownedGroupsOf([mkGroup('9001', 'A')], ''), isEmpty);
      expect(GroupListPolicy.ownedGroupsOf(const [], 'u1'), isEmpty);
    });
  });
}
