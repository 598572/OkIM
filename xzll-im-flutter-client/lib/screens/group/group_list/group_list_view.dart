import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/group/group_avatar.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_logic.dart';
import '../utils/group_list_policy.dart';
import 'group_list_logic.dart';

/// 群列表页（分片 4：搜索 / 置顶标记 / 失败态+重试 / 样式换令牌）。
///
/// 按 ch07-design-system.md：AppBar 默认浅灰底黑字；置顶群浅灰底+置顶图标；
/// 空态/失败态走通用配方；失败态「重试」为页面唯一主 CTA。
class GroupListView extends GetView<GroupListLogic> {
  const GroupListView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        title: Text('我加入的群聊'.tr),
        backgroundColor: OkColors.bgNav,
        foregroundColor: OkColors.textPrimary,
        elevation: 0,
        centerTitle: true,
      ),
      body: Obx(() {
        if (controller.isLoading.value) {
          return const Center(
            child: CircularProgressIndicator(color: OkColors.primary),
          );
        }

        if (controller.loadFailed.value) {
          return _buildFailedState();
        }

        final groups = controller.filteredGroups;
        // 一个群都没有：不展示搜索框，直接空态
        if (controller.groups.isEmpty) {
          return _buildEmptyState(
            icon: Icons.group_outlined,
            title: '暂无群聊'.tr,
            subtitle: '加入群聊，与朋友一起交流'.tr,
          );
        }

        return Column(
          children: [
            // 群广场审核制：我名下有待审申请时顶部入口（进审批页）
            Obx(() {
              final pending = controller.joinPendingCount.value;
              if (pending <= 0) return const SizedBox.shrink();
              return _JoinRequestsEntry(
                count: pending,
                onTap: () => controller.openJoinRequests(context),
              );
            }),
            _buildSearchField(),
            Expanded(
              child: groups.isEmpty
                  ? _buildEmptyState(
                      icon: Icons.search_off,
                      title: '未找到相关群聊'.tr,
                      subtitle: '换个关键词再试试'.tr,
                    )
                  : ListView.builder(
                      itemCount: groups.length,
                      itemBuilder: (context, index) =>
                          _buildGroupTile(groups[index]),
                    ),
            ),
          ],
        );
      }),
    );
  }

  Widget _buildSearchField() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        OkSpacing.s16,
        OkSpacing.s12,
        OkSpacing.s16,
        OkSpacing.s4,
      ),
      child: SizedBox(
        height: 48,
        child: TextField(
          controller: controller.searchController,
          onChanged: (v) => controller.searchKeyword.value = v,
          textInputAction: TextInputAction.search,
          style: OkTextStyles.secondary.copyWith(
              color: OkColors.textPrimary, fontSize: 15),
          decoration: InputDecoration(
            hintText: '搜索群聊'.tr,
            hintStyle: OkTextStyles.secondary.copyWith(
                fontSize: 15, color: OkColors.textTertiary),
            prefixIcon: const Icon(
              Icons.search,
              size: 20,
              color: OkColors.textSecondary,
            ),
            prefixIconConstraints:
                const BoxConstraints(minWidth: 44, minHeight: 20),
            contentPadding: const EdgeInsets.symmetric(vertical: 13),
            filled: true,
            // 白底胶囊（页面底 bgPage，用 surface 白卡才可见；48 高 + pill 圆角）
            fillColor: OkColors.surface,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(OkRadius.pill),
              borderSide:
                  const BorderSide(color: OkColors.dividerStrong, width: 1),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(OkRadius.pill),
              borderSide:
                  const BorderSide(color: OkColors.dividerStrong, width: 1),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(OkRadius.pill),
              borderSide:
                  const BorderSide(color: OkColors.primary, width: 1.5),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGroupTile(Map<String, dynamic> group) {
    final groupId = group['groupId']?.toString() ?? '';
    final groupName = group['groupName']?.toString() ?? '未知群聊'.tr;
    final groupAvatar = group['groupAvatar']?.toString() ?? '';
    final memberCount = group['currentCount'] ?? 0;
    final isPinned = group['isPinned'] == true;
    final unread = _unreadOf(groupId);

    return ListTile(
      tileColor: isPinned ? OkColors.bgPress : OkColors.surface,
      leading: GroupAvatar(
        groupAvatarUrl: groupAvatar,
        memberAvatarUrls: const [],
        size: 48,
        borderRadius: 8,
      ),
      title: Text(groupName, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Row(
        children: [
          Text('@x人'.trParams({'x': '$memberCount'}),
              style:
                  const TextStyle(fontSize: 12, color: OkColors.textSecondary)),
          if (unread > 0) ...[
            const SizedBox(width: OkSpacing.s4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: OkColors.danger,
                borderRadius: BorderRadius.circular(OkRadius.pill),
              ),
              child: Text('$unread',
                  style: const TextStyle(
                      fontSize: 10, color: OkColors.textInverse)),
            ),
          ],
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isPinned)
            const Padding(
              padding: EdgeInsets.only(right: OkSpacing.s4),
              child: Icon(
                Icons.push_pin,
                size: 16,
                color: OkColors.textSecondary,
              ),
            ),
          const Icon(Icons.chevron_right, color: OkColors.textTertiary),
        ],
      ),
      onTap: () => _openGroupChat(group),
    );
  }

  /// 从本地会话列表取该群未读数（未注册/无会话时为 0）
  int _unreadOf(String groupId) {
    if (groupId.isEmpty) return 0;
    try {
      final chatId = GroupListPolicy.buildGroupChatId(groupId);
      final conv =
          Get.find<ConversationLogic>().conversationList.firstWhereOrNull(
                (c) => c.chatId == chatId,
              );
      return conv?.unreadCount ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// 照稿 s-groups：点击群行直接进入群聊天
  void _openGroupChat(Map<String, dynamic> group) {
    final groupId = group['groupId']?.toString() ?? '';
    final groupName = group['groupName']?.toString() ?? '未知群聊'.tr;
    final groupAvatar = group['groupAvatar']?.toString() ?? '';
    final memberCount = group['currentCount'] ?? 0;
    final conv = Conversation(
      chatId: GroupListPolicy.buildGroupChatId(groupId),
      name: groupName,
      headImage: groupAvatar,
      lastMessage: '',
      timestamp: '',
      userId: '',
      unreadCount: 0,
      chatType: 2,
      groupId: groupId,
      groupName: groupName,
      groupAvatar: groupAvatar,
      memberCount: memberCount,
    );
    Get.toNamed(RouterName.chat, arguments: conv);
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 96,
            height: 96,
            decoration: const BoxDecoration(
              color: OkColors.bgPress,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 64, color: OkColors.textTertiary),
          ),
          const SizedBox(height: OkSpacing.s16),
          Text(title, style: OkTextStyles.title),
          const SizedBox(height: OkSpacing.s8),
          Text(subtitle, style: OkTextStyles.secondary),
        ],
      ),
    );
  }

  /// 页面级失败态（设计 §2.11）：danger 图标 + 加载失败 + 重试主按钮
  Widget _buildFailedState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 96,
            height: 96,
            decoration: const BoxDecoration(
              color: OkColors.bgPress,
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.wifi_off, size: 64, color: OkColors.danger),
          ),
          const SizedBox(height: OkSpacing.s16),
          Text('加载失败'.tr, style: OkTextStyles.title),
          const SizedBox(height: OkSpacing.s8),
          Text('请检查网络设置后重试'.tr, style: OkTextStyles.secondary),
          const SizedBox(height: OkSpacing.s16),
          FilledButton(
            onPressed: controller.loadGroups,
            style: FilledButton.styleFrom(
              backgroundColor: OkColors.primary,
              minimumSize: const Size(120, 44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(OkRadius.r8),
              ),
            ),
            child: Text(
              '重试'.tr,
              style: const TextStyle(
                color: OkColors.textInverse,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 顶部「N 条入群申请」入口 cell（照通讯录三入口配方：彩底图标 + 文案 + chevron）
class _JoinRequestsEntry extends StatelessWidget {
  const _JoinRequestsEntry({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: OkColors.surface,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: OkSpacing.s16, vertical: OkSpacing.s12),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: OkColors.warning,
                  borderRadius: BorderRadius.circular(OkRadius.r8),
                ),
                child: const Icon(Icons.person_add_alt_1_outlined,
                    size: 20, color: OkColors.textInverse),
              ),
              const SizedBox(width: OkSpacing.s12),
              Expanded(
                child: Text('@x 条入群申请'.trParams({'x': '$count'}),
                    style: OkTextStyles.secondary
                        .copyWith(color: OkColors.textPrimary)),
              ),
              const Icon(Icons.chevron_right,
                  size: 20, color: OkColors.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}
