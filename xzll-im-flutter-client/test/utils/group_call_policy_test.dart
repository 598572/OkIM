import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/utils/group_call_policy.dart';

/// feat-call-group 5.4：群通话人数上限前置校验纯函数。
/// 上限含发起人：视频≤9、语音≤16（与服务端 VideoCallServiceImpl D8 校验对齐）。
/// feat-call-group 6.2.1：群通话 55 分钟提醒阈值（token 1h 留 5 分钟缓冲）。
void main() {
  group('GroupCallPolicy 群通话时长提醒阈值（6.2.1）', () {
    test('提醒阈值 = 55 分钟（3300 秒）', () {
      expect(GroupCallPolicy.warnDurationSeconds, 55 * 60);
    });

    test('未达阈值不提醒', () {
      expect(GroupCallPolicy.shouldWarnDuration(3299), isFalse);
    });

    test('到达阈值提醒', () {
      expect(GroupCallPolicy.shouldWarnDuration(3300), isTrue);
    });

    test('超阈值仍为真（防跳秒漏判，重复提示由调用方 once 标志防）', () {
      expect(GroupCallPolicy.shouldWarnDuration(3301), isTrue);
    });
  });

  group('GroupCallPolicy.maxMembersFor', () {
    test('1=视频 → 9 人上限', () {
      expect(GroupCallPolicy.maxMembersFor(1), 9);
    });

    test('2=语音 → 16 人上限', () {
      expect(GroupCallPolicy.maxMembersFor(2), 16);
    });
  });

  group('GroupCallPolicy.validateInviteeCount', () {
    test('被邀请 0 人 → 提示至少选择一位', () {
      expect(
        GroupCallPolicy.validateInviteeCount(inviteeCount: 0, mediaType: 1),
        isNotNull,
      );
    });

    test('视频：被邀请 8 人（含发起人 9）→ 通过', () {
      expect(
        GroupCallPolicy.validateInviteeCount(inviteeCount: 8, mediaType: 1),
        isNull,
      );
    });

    test('视频：被邀请 9 人（含发起人 10，超限）→ 拦截', () {
      expect(
        GroupCallPolicy.validateInviteeCount(inviteeCount: 9, mediaType: 1),
        isNotNull,
      );
    });

    test('语音：被邀请 15 人（含发起人 16）→ 通过', () {
      expect(
        GroupCallPolicy.validateInviteeCount(inviteeCount: 15, mediaType: 2),
        isNull,
      );
    });

    test('语音：被邀请 16 人（含发起人 17，超限）→ 拦截', () {
      expect(
        GroupCallPolicy.validateInviteeCount(inviteeCount: 16, mediaType: 2),
        isNotNull,
      );
    });
  });
}
