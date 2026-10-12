import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/models/domain/friend.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/utils/member_display_name.dart';
import 'package:xzll_im_flutter_client/widgets/group/group_avatar.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_alert.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_sheet.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'group_info_logic.dart';

/// 群聊信息页（照稿 s-groupinfo / renderGroupInfo）：gi-head 1.3 倍群头像 +
/// 5 列成员网格（末位「邀请」灰格子）+ cell 组（群公告/群名/置顶/免打扰）+ 危险组。
class GroupInfoView extends GetView<GroupInfoLogic> {
  const GroupInfoView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        title: Text('群聊信息'.tr),
        backgroundColor: OkColors.bgNav,
        foregroundColor: OkColors.textPrimary,
        elevation: 0,
        centerTitle: true,
      ),
      body: Obx(() {
        if (controller.isLoading.value && controller.groupInfo.value == null) {
          return const Center(
              child: CircularProgressIndicator(color: OkColors.primary));
        }
        final groupInfo = controller.groupInfo.value;
        final groupName = groupInfo?['groupName']?.toString() ??
            controller.conversation.groupName ??
            '群聊'.tr;

        return ListView(
          children: [
            // gi-head：1.3 倍群头像 + 群名 + 群号
            Container(
              color: OkColors.surface,
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Column(
                children: [
                  Transform.scale(
                    scale: 1.3,
                    child: GroupAvatar(
                      groupAvatarUrl: groupInfo?['groupAvatar']?.toString(),
                      memberAvatarUrls: controller.memberList
                          .map((m) => m['headImage']?.toString() ?? '')
                          .where((u) => u.isNotEmpty)
                          .take(9)
                          .toList(),
                      size: 64,
                      borderRadius: 12,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(groupName,
                      style:
                          OkTextStyles.title.copyWith(fontSize: 18)),
                  // NP-09：原先这里显示「群号：<19 位雪花 ID>」——无人类可读性
                  // 且原型为 6 位短号（需服务端生成，跨端成本高，方案拍板先隐藏）。
                  // 短号方案立项后再补回该行。
                ],
              ),
            ),
            const SizedBox(height: OkSpacing.s8),

            // gi-members：5 列成员网格 + 末位邀请格子
            Container(
              color: OkColors.surface,
              padding: const EdgeInsets.all(OkSpacing.s16),
              child: GridView.count(
                crossAxisCount: 5,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: OkSpacing.s12,
                crossAxisSpacing: OkSpacing.s4,
                childAspectRatio: 0.78,
                children: [
                  ...controller.memberList.take(9).map(_memberCell),
                  // 走查9轮：>9 人时第 10 个成员起不可见、成员管理不可达——
                  // 增加「全部成员 N 人」格子（接活 goToMemberManager 死路由）
                  if (controller.memberList.length > 9)
                    _allMembersCell(context),
                  _inviteCell(),
                ],
              ),
            ),
            const SizedBox(height: OkSpacing.s8),

            // cell 组：群公告 / 群名 / 置顶 / 免打扰
            Container(
              color: OkColors.surface,
              child: Column(children: [
                _cell(
                  label: '群公告'.tr,
                  value: _noticePreview(),
                  onTap: controller.goToNotice,
                ),
                // 群广场审核制：加入申请入口已迁移至群聊页顶部横条 +
                // 通讯录群聊列表顶部入口（产品定论：进群资料才能看不合适）
                _cell(
                  label: '群聊名称'.tr,
                  value: groupName,
                  onTap: () => _rename(context, groupName),
                ),
                _switchCell(
                  label: '置顶聊天'.tr,
                  value: controller.isPinned.value,
                  onChanged: controller.togglePin,
                ),
                _switchCell(
                  label: '消息免打扰'.tr,
                  value: controller.isMuted.value,
                  onChanged: controller.toggleMute,
                ),
                if (controller.isOwner.value || controller.isAdmin.value) ...[
                  _switchCell(
                    label: '全员禁言'.tr,
                    value: controller.isAllMuted.value,
                    onChanged: controller.toggleAllMute,
                  ),
                  // 第12章 D 批：群助手开关（群聊且群主/管理员可见；状态进页时
                  // 由 status 接口回显，开/关分别调 enable/disable，失败 toast msg）
                  _switchCell(
                    label: '群助手'.tr,
                    value: controller.isAssistantEnabled.value,
                    onChanged: controller.toggleAssistant,
                  ),
                ],
              ]),
            ),
            const SizedBox(height: OkSpacing.s8),

            // 危险组：清空记录（黑字）/ 退出群聊（红字；群主为解散）
            Container(
              color: OkColors.surface,
              child: Column(children: [
                _cell(
                  label: '清空聊天记录'.tr,
                  value: '',
                  onTap: () => _clearRecords(context),
                ),
                _cell(
                  label: controller.isOwner.value ? '解散群聊'.tr : '退出群聊'.tr,
                  value: '',
                  danger: true,
                  onTap: controller.isOwner.value
                      ? controller.dissolveGroup
                      : controller.quitGroup,
                ),
              ]),
            ),
            const SizedBox(height: OkSpacing.s24),
          ],
        );
      }),
    );
  }

  String _noticePreview() {
    final n = controller.groupInfo.value?['notice']?.toString() ?? '';
    return n.isEmpty ? '未设置'.tr : n;
  }

  Future<void> _rename(BuildContext context, String current) async {
    final v = await OkSheet.showInput(context,
        title: '群聊名称'.tr, hint: '输入新的群名称'.tr, initialValue: current);
    if (v == null || v.isEmpty) return;
    await controller.editGroupName(preset: v);
  }

  Future<void> _clearRecords(BuildContext context) async {
    final ok = await OkAlert.danger(context,
        title: '清空聊天记录'.tr,
        body: '清空后不可恢复，确定清空吗？'.tr,
        okLabel: '清空'.tr);
    if (ok == true) {
      // CH7W-032：await 真实清空结果再给反馈（原实现不 await 先弹「已清空」=
      // 假成功；且依赖 Get.isRegistered<ChatLogic>() 跨页实例，未进过聊天页
      // 就提示「请先进入该群聊天页后清空」）。复用聊天页真清空的独立实现。
      final serverOk = await controller.clearChatRecords();
      if (serverOk) {
        OkToast.showToast('已清空聊天记录'.tr);
      } else {
        OkToast.showToast('本机已清空；云端记录清理失败，稍后可重试'.tr, err: true);
      }
    }
  }

  /// 「全部成员 N 人」格子（走查9轮）：>9 人时展示，点击进成员管理页
  Widget _allMembersCell(BuildContext context) {
    return InkWell(
      onTap: controller.goToMemberManager,
      borderRadius: BorderRadius.circular(OkRadius.r8),
      child: Column(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(OkRadius.r8),
              color: OkColors.bgPage,
              border: Border.all(color: OkColors.divider, width: 1),
            ),
            child: const Icon(Icons.people_outline,
                size: 22, color: OkColors.textSecondary),
          ),
          const SizedBox(height: 6),
          Text(
            '全部@x人'.trParams({'x': '${controller.memberList.length}'}),
            style: OkTextStyles.caption
                .copyWith(fontSize: 10, color: OkColors.textSecondary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _memberCell(Map<String, dynamic> member) {
    final headImage = member['headImage']?.toString();
    final displayName = memberDisplayName(member);
    final memberId = member['userId']?.toString() ?? '';
    // 点击成员 → 面板：发消息 / 查看资料（review P1：原纯展示无手势）
    return InkWell(
      onTap: memberId.isEmpty || memberId == controller.currentUserId
          ? null
          : () => _openMemberActions(memberId, displayName, headImage),
      borderRadius: BorderRadius.circular(OkRadius.r8),
      child: Column(
        children: [
          // CH7W-065：OkAvatar 收编，取色统一 avatarColorFor
          OkAvatar(
            name: displayName,
            imageUrl: headImage,
            size: OkAvatarSize.l,
          ),
          const SizedBox(height: OkSpacing.s4),
          Text(
            displayName,
            style: OkTextStyles.micro.copyWith(
                fontSize: 11, color: OkColors.textSecondary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  /// 群成员操作面板（照稿 gi-m 点击语义：发消息/查看资料）
  void _openMemberActions(
      String memberId, String displayName, String? headImage) {
    OkSheet.show(
      Get.context!,
      title: displayName,
      actions: [
        OkSheetAction(
          label: '发消息'.tr,
          icon: Icons.chat_bubble_outline,
          onTap: () => Get.toNamed(
            RouterName.chat,
            // 跳转契约：ChatLogic.onInit 强转 Conversation（review P0 实锤）
            arguments: Conversation(
              name: displayName,
              headImage: headImage ?? '',
              lastMessage: '',
              timestamp: '',
              userId: controller.currentUserId,
              unreadCount: 0,
              chatType: 1,
              targetUserId: memberId,
            ),
          ),
        ),
        OkSheetAction(
          label: '查看资料'.tr,
          icon: Icons.person_outline,
          onTap: () => Get.toNamed(
            RouterName.friendProfile,
            arguments: Friend(
              friendId: memberId,
              friendName: displayName,
              friendFullName: displayName,
              friendAvatar: headImage,
            ),
          ),
        ),
      ],
    );
  }

  /// 末位「+邀请」灰格子（照稿 .gi-m.add → 弹好友选择器加人）
  Widget _inviteCell() {
    return InkWell(
      onTap: controller.goToAddMembers,
      child: Column(
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: OkColors.bgPress,
              borderRadius: BorderRadius.circular(OkRadius.r8),
            ),
            child: const Icon(Icons.add, size: 20, color: OkColors.textTertiary),
          ),
          const SizedBox(height: OkSpacing.s4),
          Text('邀请'.tr,
              style: OkTextStyles.micro
                  .copyWith(fontSize: 11, color: OkColors.textSecondary)),
        ],
      ),
    );
  }

  Widget _cell({
    required String label,
    required String value,
    VoidCallback? onTap,
    bool danger = false,
    int badgeCount = 0,
  }) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: OkSpacing.s16, vertical: 12),
        decoration: const BoxDecoration(
          border:
              Border(bottom: BorderSide(color: OkColors.divider, width: 0.5)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(label,
                  style: OkTextStyles.body.copyWith(
                      color: danger ? OkColors.danger : OkColors.textPrimary)),
            ),
            if (badgeCount > 0) ...[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: OkColors.danger,
                  borderRadius: BorderRadius.circular(OkRadius.pill),
                ),
                constraints: const BoxConstraints(minWidth: 16),
                alignment: Alignment.center,
                child: Text(
                  badgeCount > 99 ? '99+' : '$badgeCount',
                  style: const TextStyle(
                      fontSize: 11,
                      color: OkColors.textInverse,
                      fontWeight: FontWeight.w500),
                ),
              ),
              const SizedBox(width: OkSpacing.s4),
            ],
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Text(value,
                  style: OkTextStyles.secondary,
                  overflow: TextOverflow.ellipsis),
            ),
            const SizedBox(width: OkSpacing.s4),
            const Icon(Icons.chevron_right,
                size: 16, color: OkColors.textTertiary),
          ],
        ),
      ),
    );
  }

  /// 开关行（照稿 .cell + .ok-switch 48x28 胶囊）
  Widget _switchCell({
    required String label,
    required bool value,
    ValueChanged<bool>? onChanged,
  }) {
    return InkWell(
      onTap: () => onChanged?.call(!value),
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: OkSpacing.s16, vertical: 12),
        decoration: const BoxDecoration(
          border:
              Border(bottom: BorderSide(color: OkColors.divider, width: 0.5)),
        ),
        child: Row(
          children: [
            Expanded(child: Text(label, style: OkTextStyles.body)),
            GestureDetector(
              onTap: () => onChanged?.call(!value),
              child: _PillSwitch(value: value),
            ),
          ],
        ),
      ),
    );
  }
}

/// 48x28 胶囊开关（照稿 .ok-switch；OkSheet._OkSwitch 的页面级复制品）
class _PillSwitch extends StatelessWidget {
  const _PillSwitch({required this.value});
  final bool value;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: const Cubic(0.32, 0.72, 0, 1),
      width: 48,
      height: 28,
      padding: const EdgeInsets.all(1),
      decoration: BoxDecoration(
        color: value ? OkColors.primary : OkColors.bgChat,
        borderRadius: BorderRadius.circular(OkRadius.pill),
        border: Border.all(
            color: value ? OkColors.primary : OkColors.dividerStrong,
            width: 0.5),
      ),
      child: AnimatedAlign(
        duration: const Duration(milliseconds: 220),
        curve: const Cubic(0.32, 0.72, 0, 1),
        alignment: value ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: 24,
          height: 24,
          decoration: const BoxDecoration(
            color: OkColors.surface,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                  color: Color(0x40000000), blurRadius: 3, offset: Offset(0, 1))
            ],
          ),
        ),
      ),
    );
  }
}
