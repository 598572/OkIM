import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/friend.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_flutter_client/services/user_info_service.dart';

/// PP-033：enrich 重建分支丢字段回归——重建时透传 remark/personSign/online/userStatus，
/// 名称/头像/性别仍按原 `??` 兜底逻辑补全。修复口径：抽纯函数 mergeFriendInfo（内部 copyWith 保留原字段）。
void main() {
  Friend baseFriend() => Friend(
        friendId: '42',
        friendName: 'kurban',
        remark: '测试备注R2',
        personSign: '静水深流',
        online: true,
        userStatus: 4,
        blackFlag: false,
      );

  UserInfo baseUserInfo() => UserInfo(
        userId: '42',
        userName: 'kurban',
        userFullName: '库尔班',
        headImage: 'http://cdn/a.png',
        sex: 1,
      );

  group('UserInfoService.mergeFriendInfo PP-033 字段透传', () {
    test('补全重建不得丢 remark/personSign/online/userStatus（现状必丢，先失败）', () {
      final merged = UserInfoService.mergeFriendInfo(baseFriend(), baseUserInfo());
      expect(merged.remark, '测试备注R2');
      expect(merged.personSign, '静水深流');
      expect(merged.online, isTrue);
      expect(merged.userStatus, 4);
    });

    test('名称/全称/头像/性别仍按原逻辑用 userInfo 兜底补全', () {
      final merged = UserInfoService.mergeFriendInfo(baseFriend(), baseUserInfo());
      expect(merged.friendName, 'kurban'); // 原有值不覆盖
      expect(merged.friendFullName, '库尔班'); // 缺失时兜底
      expect(merged.friendAvatar, 'http://cdn/a.png');
      expect(merged.friendSex, 1);
    });

    test('friend 原有 null 字段且 userInfo 也无值时保持 null，不抛异常', () {
      final merged = UserInfoService.mergeFriendInfo(
        Friend(friendId: '42'),
        UserInfo(userId: '42', userName: 'kurban'),
      );
      expect(merged.friendFullName, isNull);
      expect(merged.friendAvatar, isNull);
      expect(merged.remark, isNull);
    });

    test('Friend.copyWith 单独可用：改备注其余字段保留（PP-036 就地更新基础）', () {
      final updated = baseFriend().copyWith(remark: '新备注');
      expect(updated.remark, '新备注');
      expect(updated.personSign, '静水深流');
      expect(updated.online, isTrue);
      expect(updated.friendId, '42');
    });
  });
}
