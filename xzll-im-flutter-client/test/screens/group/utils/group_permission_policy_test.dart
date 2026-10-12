import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/group/utils/group_permission_policy.dart';

/// GroupPermissionPolicy 单测（feat-group-permissions：从 group_members_logic /
/// chat_logic 抽出的纯函数，钉住权限矩阵 + 输入框置灰条件）。
///
/// 矩阵参考 openspec/changes/feat-group-permissions/specs/group/spec.md：
/// - 单人禁言/解禁：群主(除自己/群主) ✓、管理员(仅普通成员) ✓、普通 ✗
/// - 转让群主：群主(点非群主) ✓、其他 ✗
/// - 全员禁言豁免：群主/管理员可发言
void main() {
  group('canMuteMember', () {
    test('CM1: 群主禁言普通成员 → true', () {
      expect(
        GroupPermissionPolicy.canMuteMember(
          isOwner: true,
          isAdmin: false,
          memberRole: 3,
          isSelf: false,
        ),
        isTrue,
      );
    });

    test('CM2: 群主禁言管理员 → true', () {
      expect(
        GroupPermissionPolicy.canMuteMember(
          isOwner: true,
          isAdmin: false,
          memberRole: 2,
          isSelf: false,
        ),
        isTrue,
      );
    });

    test('CM3: 群主禁言自己(isSelf) → false（约束：不能操作自己）', () {
      expect(
        GroupPermissionPolicy.canMuteMember(
          isOwner: true,
          isAdmin: false,
          memberRole: 1,
          isSelf: true,
        ),
        isFalse,
      );
    });

    test('CM4: 任何角色对群主(memberRole=1)发起 → false（群主不能被禁言）', () {
      expect(
        GroupPermissionPolicy.canMuteMember(
          isOwner: true,
          isAdmin: false,
          memberRole: 1,
          isSelf: false,
        ),
        isFalse,
      );
    });

    test('CM5: 管理员禁言普通成员 → true', () {
      expect(
        GroupPermissionPolicy.canMuteMember(
          isOwner: false,
          isAdmin: true,
          memberRole: 3,
          isSelf: false,
        ),
        isTrue,
      );
    });

    test('CM6: 管理员禁言另一管理员 → false（仅普通成员）', () {
      expect(
        GroupPermissionPolicy.canMuteMember(
          isOwner: false,
          isAdmin: true,
          memberRole: 2,
          isSelf: false,
        ),
        isFalse,
      );
    });

    test('CM7: 管理员禁言群主 → false', () {
      expect(
        GroupPermissionPolicy.canMuteMember(
          isOwner: false,
          isAdmin: true,
          memberRole: 1,
          isSelf: false,
        ),
        isFalse,
      );
    });

    test('CM8: 普通成员禁言普通成员 → false', () {
      expect(
        GroupPermissionPolicy.canMuteMember(
          isOwner: false,
          isAdmin: false,
          memberRole: 3,
          isSelf: false,
        ),
        isFalse,
      );
    });

    test('CM9: 管理员操作自己(普通成员态) → false', () {
      // 管理员看自己的 memberRole 是 2，这里构造 isSelf 兜底
      expect(
        GroupPermissionPolicy.canMuteMember(
          isOwner: false,
          isAdmin: true,
          memberRole: 3,
          isSelf: true,
        ),
        isFalse,
      );
    });
  });

  group('canTransferOwner', () {
    test('CT1: 群主转让给普通成员 → true', () {
      expect(
        GroupPermissionPolicy.canTransferOwner(
          isOwner: true,
          memberRole: 3,
          isSelf: false,
        ),
        isTrue,
      );
    });

    test('CT2: 群主转让给管理员 → true', () {
      expect(
        GroupPermissionPolicy.canTransferOwner(
          isOwner: true,
          memberRole: 2,
          isSelf: false,
        ),
        isTrue,
      );
    });

    test('CT3: 群主转让给自己(isSelf) → false（防误操作 + 语义无意义）', () {
      expect(
        GroupPermissionPolicy.canTransferOwner(
          isOwner: true,
          memberRole: 1,
          isSelf: true,
        ),
        isFalse,
      );
    });

    test('CT4: 管理员发起转让 → false（仅群主可发起）', () {
      expect(
        GroupPermissionPolicy.canTransferOwner(
          isOwner: false,
          memberRole: 3,
          isSelf: false,
        ),
        isFalse,
      );
    });

    test('CT5: 普通成员发起转让 → false', () {
      expect(
        GroupPermissionPolicy.canTransferOwner(
          isOwner: false,
          memberRole: 3,
          isSelf: false,
        ),
        isFalse,
      );
    });
  });

  group('shouldDisableInput', () {
    test('SI1: 当前用户被单人禁言(isMuted) → true（输入框置灰）', () {
      expect(
        GroupPermissionPolicy.shouldDisableInput(
          isMuted: true,
          allMuted: false,
          isOwner: false,
          isAdmin: false,
        ),
        isTrue,
      );
    });

    test('SI2: 全员禁言 + 普通成员 → true', () {
      expect(
        GroupPermissionPolicy.shouldDisableInput(
          isMuted: false,
          allMuted: true,
          isOwner: false,
          isAdmin: false,
        ),
        isTrue,
      );
    });

    test('SI3: 全员禁言 + 群主豁免 → false', () {
      expect(
        GroupPermissionPolicy.shouldDisableInput(
          isMuted: false,
          allMuted: true,
          isOwner: true,
          isAdmin: false,
        ),
        isFalse,
      );
    });

    test('SI4: 全员禁言 + 管理员豁免 → false', () {
      expect(
        GroupPermissionPolicy.shouldDisableInput(
          isMuted: false,
          allMuted: true,
          isOwner: false,
          isAdmin: true,
        ),
        isFalse,
      );
    });

    test('SI5: 无禁言 → false', () {
      expect(
        GroupPermissionPolicy.shouldDisableInput(
          isMuted: false,
          allMuted: false,
          isOwner: false,
          isAdmin: false,
        ),
        isFalse,
      );
    });

    test('SI6: 单人禁言 + 全员禁言 + 群主 → true（单人禁言优先，群主不豁免单人禁言）', () {
      // spec 约束"群主不能被禁言"，服务端保证 isMuted 对群主恒 false；
      // 纯函数不预设该不变量，isMuted=true 即置灰（防御）。
      expect(
        GroupPermissionPolicy.shouldDisableInput(
          isMuted: true,
          allMuted: true,
          isOwner: true,
          isAdmin: false,
        ),
        isTrue,
      );
    });
  });

  group('muteActionLabel', () {
    test('LB1: muteFlag=1 → "解除禁言"', () {
      expect(GroupPermissionPolicy.muteActionLabel(muteFlag: 1), '解除禁言');
    });

    test('LB2: muteFlag=0 → "禁言"', () {
      expect(GroupPermissionPolicy.muteActionLabel(muteFlag: 0), '禁言');
    });

    test('LB3: muteFlag 缺省 → "禁言"', () {
      expect(GroupPermissionPolicy.muteActionLabel(muteFlag: null), '禁言');
    });
  });

  group('disabledInputHint', () {
    test('DH1: 单人禁言 → "您已被禁言"（单人禁言优先级最高）', () {
      expect(
        GroupPermissionPolicy.disabledInputHint(
          isMuted: true,
          allMuted: true,
          isOwner: false,
          isAdmin: false,
        ),
        '您已被禁言',
      );
    });

    test('DH2: 全员禁言 + 普通成员 → "全员禁言中"', () {
      expect(
        GroupPermissionPolicy.disabledInputHint(
          isMuted: false,
          allMuted: true,
          isOwner: false,
          isAdmin: false,
        ),
        '全员禁言中',
      );
    });

    test('DH3: 全员禁言 + 群主豁免 → 兜底文案（非禁言原因）', () {
      // 群主豁免全员禁言，若仍走到此函数说明是其它原因（解散/退出）
      expect(
        GroupPermissionPolicy.disabledInputHint(
          isMuted: false,
          allMuted: true,
          isOwner: true,
          isAdmin: false,
        ),
        '您不在该群聊中，无法发送消息',
      );
    });

    test('DH4: 无禁言 → 兜底文案（解散/退出场景）', () {
      expect(
        GroupPermissionPolicy.disabledInputHint(
          isMuted: false,
          allMuted: false,
          isOwner: false,
          isAdmin: false,
        ),
        '您不在该群聊中，无法发送消息',
      );
    });
  });

  group('groupSendFailHint', () {
    // feat-group-permissions：群发失败提示。服务端 GROUP_SEND code=-5(MUTED) 透传到
    // 客户端，精准提示"您已被禁言"；其余 fail 按禁言态推断（兼容旧链路/解散/退出）。
    test('GF1: code=-5(MUTED) → "您已被禁言"（服务端业务码优先，无需依赖本地禁言态）', () {
      expect(
        GroupPermissionPolicy.groupSendFailHint(
          code: -5,
          isMuted: false,
          allMuted: false,
          isOwner: false,
          isAdmin: false,
        ),
        '您已被禁言',
      );
    });

    test('GF2: code=-5 即便本地未同步禁言态仍提示禁言（服务端码是权威）', () {
      // 禁言广播可能晚到，本地 isMuted/allMuted 仍 false；服务端 -5 已能定论
      expect(
        GroupPermissionPolicy.groupSendFailHint(
          code: -5,
          isMuted: false,
          allMuted: false,
          isOwner: false,
          isAdmin: false,
        ),
        '您已被禁言',
      );
    });

    test('GF3: code=null（旧链路/非群发）+ 单人禁言态 → 走推断文案', () {
      expect(
        GroupPermissionPolicy.groupSendFailHint(
          code: null,
          isMuted: true,
          allMuted: false,
          isOwner: false,
          isAdmin: false,
        ),
        '您已被禁言',
      );
    });

    test('GF4: code=null + 全员禁言 + 普通成员 → "全员禁言中"', () {
      expect(
        GroupPermissionPolicy.groupSendFailHint(
          code: null,
          isMuted: false,
          allMuted: true,
          isOwner: false,
          isAdmin: false,
        ),
        '全员禁言中',
      );
    });

    test('GF5: code=null + 无禁言 → 兜底文案（解散/退出）', () {
      expect(
        GroupPermissionPolicy.groupSendFailHint(
          code: null,
          isMuted: false,
          allMuted: false,
          isOwner: false,
          isAdmin: false,
        ),
        '您不在该群聊中，无法发送消息',
      );
    });

    test('GF6: code=0（普通失败，非 -5）→ 走推断兜底（不被误判为禁言）', () {
      expect(
        GroupPermissionPolicy.groupSendFailHint(
          code: 0,
          isMuted: false,
          allMuted: false,
          isOwner: false,
          isAdmin: false,
        ),
        '您不在该群聊中，无法发送消息',
      );
    });

    test('GF7: code=-5 优先于本地全员禁言态（服务端码胜出）', () {
      // 即便本地 allMuted=true 且是普通成员（推断应为"全员禁言中"），
      // 服务端 -5 明确表示单人禁言，优先取服务端语义
      expect(
        GroupPermissionPolicy.groupSendFailHint(
          code: -5,
          isMuted: false,
          allMuted: true,
          isOwner: false,
          isAdmin: false,
        ),
        '您已被禁言',
      );
    });
  });
}
