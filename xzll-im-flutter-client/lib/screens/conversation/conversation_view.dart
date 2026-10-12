import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:pull_down_button/pull_down_button.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_logic.dart';
import 'package:xzll_im_flutter_client/screens/assistant/assistant_todo_page.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_summary.dart';
import 'package:xzll_im_flutter_client/screens/conversation/utils/conversation_time.dart';
import 'package:xzll_im_flutter_client/screens/home/home_logic.dart';
import 'package:xzll_im_flutter_client/services/call_badge_service.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/network_status_banner.dart';
import 'package:xzll_im_flutter_client/widgets/group/group_avatar.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_alert.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_long_press.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_page_states.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_sheet.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_swipe_action.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// 会话列表（分片 1 照稿：docs/design/ch07-okim-prototype.html 会话列表页）。
///
/// 稿要点：置顶浅灰底（bg-press）/ 草稿「草稿：」红前缀 / 群成员+消息类型前缀 /
/// 分割线 0.5px indent 76 / 未读 badge danger / 长按菜单图标+删除红色区 /
/// 左滑删除可撤销（Snackbar 撤销）/ 空态·加载·失败态按稿。
class ConversationView extends GetView<ConversationLogic> {
  const ConversationView({super.key});

  /// 获取会话显示名称
  String _getConversationName(Conversation conversation) {
    if (conversation.chatType == 2) {
      // CH7W-043：群聊用兜底名（群名 → 会话名 → 「群聊(尾号)」），
      // 弱网补全失败也能区分多个群
      return fallbackGroupName(conversation);
    }
    return conversation.targetUserName ?? conversation.name ?? '未知用户'.tr;
  }

  /// 获取会话头像（48 圆角方 r-8，微信风格）
  Widget _getConversationAvatar(Conversation conversation) {
    const size = OkAvatarSize.xl;
    const radius = OkRadius.r8;

    if (conversation.chatType == 2) {
      return Obx(() {
        final memberAvatars =
            controller.groupMemberAvatars[conversation.groupId] ?? [];
        return GroupAvatar(
          groupAvatarUrl: conversation.groupAvatar,
          memberAvatarUrls: memberAvatars,
          size: size,
          borderRadius: radius,
          // 走查反馈：右上角「群」标识小徽标（替代成员数角标——单聊/群聊
          // 一眼区分；成员数字段已下发，仍保留在模型里备用）
          showGroupMark: true,
        );
      });
    }

    // 单聊头像（CH7W-065：OkAvatar 收编，取色统一 avatarColorFor）
    return OkAvatar(
      name: _getConversationName(conversation),
      imageUrl: conversation.targetUserAvatar,
      size: size,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("OkIM"),
        centerTitle: true,
        actions: [
          // M3 通用智能助手入口：跨会话聚合提问 + 全局待办（无需先选会话）
          IconButton(
            icon: const Icon(Icons.auto_awesome),
            tooltip: '智能助手'.tr,
            onPressed: () => Get.toNamed(RouterName.assistantHome),
          ),
          // 独立待办入口（E-UX：待办不再藏在助手面板第三个 tab，首页一眼可见）
          const AssistantTodoEntryButton(),
          IconButton(
            // 通话历史入口，未接来电红点（feat-call-c2c-experience 5.2）
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                const Icon(Icons.phone_outlined),
                Obx(() {
                  final count = CallBadgeService.to.missedCount.value;
                  if (count <= 0) return const SizedBox.shrink();
                  return Positioned(
                    right: -3,
                    top: -3,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: OkColors.danger,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: OkColors.surface, width: 1),
                      ),
                      constraints: const BoxConstraints(minWidth: 16),
                      child: Text(
                        count > 99 ? '99+' : '$count',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  );
                }),
              ],
            ),
            onPressed: () => Get.toNamed(RouterName.callHistory),
          ),
          // 全局消息搜索入口（走查 7 轮：GlobalSearchView 已有路由，此前无入口）
          IconButton(
            icon: const Icon(Icons.search),
            onPressed: () => Get.toNamed(RouterName.globalSearch),
          ),
          PullDownButton(
            routeTheme: PullDownMenuRouteTheme(width: 150),
            itemBuilder: (BuildContext context) {
              return [
                PullDownMenuItem(
                  onTap: controller.goToAddFriend,
                  title: "添加好友".tr,
                  icon: Icons.person_add_alt,
                ),
                PullDownMenuItem(
                  onTap: controller.createGroupChat,
                  title: "创建群聊".tr,
                  icon: Icons.group_add_outlined,
                ),
                PullDownMenuItem(
                  onTap: controller.scanQRCode,
                  title: "扫一扫".tr,
                  icon: Icons.qr_code_scanner_outlined,
                ),
              ];
            },
            buttonBuilder:
                (BuildContext context, Future<void> Function() showMenu) {
                  return IconButton(
                    onPressed: showMenu,
                    icon: Icon(Icons.add_circle_outline),
                  );
                },
          ),
        ],
      ),
      body: Column(
        children: [
          // ✅ 网络状态横幅
          const NetworkStatusBanner(),
          Expanded(
            child: Obx(() {
              // 四态接基座 OkPageStates（照稿 .screen[data-state]）：
              // loading 骨架 / 品牌空态 + CTA / failed 重试 / normal 列表
              final OkPageState state;
              if (controller.isLoading.value &&
                  controller.conversationList.isEmpty) {
                state = OkPageState.loading;
              } else if (controller.errorMessage.value.isNotEmpty &&
                  controller.conversationList.isEmpty) {
                state = OkPageState.failed;
              } else if (controller.conversationList.isEmpty) {
                state = OkPageState.empty;
              } else {
                state = OkPageState.normal;
              }

              return OkPageStates(
                state: state,
                skeletonRows: 9,
                skeletonAvatarSize: 48,
                empty: OkEmptyData(
                  title: '暂无会话'.tr,
                  subtitle: '和朋友打个招呼，开始聊天吧'.tr,
                  ctaLabel: '发起聊天'.tr,
                  onCta: () {
                    // 按稿：空态 CTA 切到通讯录 Tab
                    if (Get.isRegistered<HomeLogic>()) {
                      Get.find<HomeLogic>().changePage(1);
                    } else {
                      Get.toNamed(RouterName.userSearch);
                    }
                  },
                ),
                onRetry: controller.loadConversations,
                child: RefreshIndicator(
                  color: OkColors.primary,
                  onRefresh: controller.refreshConversations,
                  // PP-067：触底加载下一页（此前无任何触底监听，只有首屏 20 条）
                  child: NotificationListener<ScrollEndNotification>(
                    onNotification: (notification) {
                      final m = notification.metrics;
                      if (m.pixels >= m.maxScrollExtent - 80) {
                        controller.loadMoreConversations();
                      }
                      return false;
                    },
                    child: ListView.builder(
                      itemBuilder: (BuildContext context, int index) {
                        if (index >= controller.conversationList.length) {
                          return _buildLoadMoreFooter(controller);
                        }
                        final conversation = controller.conversationList[index];
                        return _buildConversationItem(context, conversation);
                      },
                      itemCount: controller.conversationList.length + 1,
                    ),
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  /// 列表底部「加载更多」项（PP-067）。
  /// 加载中显示菊花；加载完且无更多时收起为零高度，不占位。
  Widget _buildLoadMoreFooter(ConversationLogic controller) {
    return Obx(() {
      if (!controller.isLoadingMore.value) {
        if (!controller.hasMore.value &&
            controller.conversationList.isNotEmpty) {
          return SizedBox(
            height: 36,
            child: Center(
              child: Text(
                '没有更多会话了'.tr,
                style: TextStyle(fontSize: 12, color: OkColors.textTertiary),
              ),
            ),
          );
        }
        return const SizedBox.shrink();
      }
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: OkColors.primary,
            ),
          ),
        ),
      );
    });
  }

  // ==================== 会话条目 ====================

  Widget _buildConversationItem(
    BuildContext context,
    Conversation conversation,
  ) {
    final isPinned = conversation.isPinned;
    final isMuted = conversation.isMuted;

    final item = OkLongPress(
      // 长按 400ms 弹会话操作（照稿 initSwipe pointerdown 400ms 定时）
      duration: const Duration(milliseconds: 400),
      onLongPressStart: () =>
          _showConversationContextMenu(context, conversation),
      onTap: () => controller.openChat(conversation),
      child: Container(
        // 置顶浅灰底（--ds-bg-press），普通项白底
        color: isPinned ? OkColors.bgPress : OkColors.surface,
        // CH7W-068：垂直 12→10 对齐通讯录行基线（作者反馈行距偏大）
        padding: const EdgeInsets.fromLTRB(
          OkSpacing.s16,
          OkSpacing.s12 - 2,
          OkSpacing.s16,
          OkSpacing.s12 - 2,
        ),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _getConversationAvatar(conversation),
                const SizedBox(width: OkSpacing.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 首行：昵称 + 群标签 + 时间
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Text(
                              _getConversationName(conversation),
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                                color: OkColors.textPrimary,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (conversation.chatType == 2)
                            Container(
                              margin: const EdgeInsets.only(
                                right: OkSpacing.s4,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              // 走查反馈：原灰边框灰字几乎隐形，单聊/群聊区分
                              // 不明显——改主题色浅底+主题色字（微信群标签强度）
                              decoration: BoxDecoration(
                                color: OkColors.primarySoft,
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: Text(
                                '群'.tr,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: OkColors.primary,
                                ),
                              ),
                            ),
                          Text(
                            // CH7W-001：展示层统一格式化（毫秒→今天HH:mm/昨天/周X），
                            // 旧格式数据原样兜底
                            formatConversationTime(conversation.timestamp),
                            style: const TextStyle(
                              fontSize: 12,
                              color: OkColors.textTertiary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: OkSpacing.s4),
                      // 次行：摘要（草稿红前缀/发送者前缀/类型前缀）+ 免打扰图标 + 未读角标
                      Row(
                        children: [
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  for (final seg in buildConversationSegments(
                                    conversation,
                                  ))
                                    TextSpan(
                                      text: seg.text,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: _segmentColor(seg.style),
                                      ),
                                    ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (isMuted)
                            const Padding(
                              padding: EdgeInsets.only(left: OkSpacing.s8),
                              child: Icon(
                                Icons.notifications_off,
                                size: 14,
                                color: OkColors.textTertiary,
                              ),
                            ),
                          // 走查9轮：置顶会话同样显示未读角标（微信一致）
                          if (conversation.unreadCount > 0)
                            Padding(
                              padding: const EdgeInsets.only(
                                left: OkSpacing.s8,
                              ),
                              child: isMuted
                                  // 免打扰：7px 灰环红点（不显数字）
                                  ? Container(
                                      width: 8,
                                      height: 8,
                                      decoration: BoxDecoration(
                                        color: OkColors.danger,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: OkColors.surface,
                                          width: 2,
                                        ),
                                      ),
                                    )
                                  // 未读角标：danger 底白字，>99 显示 99+
                                  : Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: OkColors.danger,
                                        borderRadius: BorderRadius.circular(9),
                                      ),
                                      constraints: const BoxConstraints(
                                        minWidth: 18,
                                        minHeight: 18,
                                      ),
                                      alignment: Alignment.center,
                                      child: Text(
                                        conversation.unreadCount > 99
                                            ? '99+'
                                            : '${conversation.unreadCount}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            // 微信风格淡分割线（0.5px，左侧 76 indent 对齐头像内边距）
            // CH7W-068：去掉原 Padding(top:12)——它把行缝撑到 36.5px（通讯录
            // 基线 20.5px）；分割线贴内容，行缝由容器垂直 padding 提供
            const Divider(
              height: 0.5,
              thickness: 0.5,
              indent: 76,
              color: OkColors.divider,
            ),
          ],
        ),
      ),
    );

    // 左滑跟手露出 88px 红删除（照稿 .swipe-item/.del + OkSwipeAction 吸附/-44 阈值）
    return OkSwipeAction(
      key: ValueKey('conv_${conversation.chatId ?? conversation.targetUserId}'),
      child: item,
      actions: [
        OkSwipeActionItem(
          label: '删除'.tr,
          onTap: () => _showDeleteConfirmDialog(context, conversation),
        ),
      ],
    );
  }

  Color _segmentColor(ConversationSegmentStyle style) {
    switch (style) {
      case ConversationSegmentStyle.draft:
        return OkColors.danger; // 草稿红前缀（按稿 .draft）
      case ConversationSegmentStyle.atMe:
        return OkColors.danger; // CH7W-069：[有人@我] 红（微信基准）
      case ConversationSegmentStyle.typeTag:
        return OkColors.textTertiary; // 消息类型前缀 [图片]
      case ConversationSegmentStyle.sender:
      case ConversationSegmentStyle.plain:
        return OkColors.textSecondary;
    }
  }
  // ==================== 长按菜单（照稿 openConvMenu + OkSheet） ====================

  /// 长按 400ms 弹会话操作：置顶/消息免打扰/(群聊信息)/删除(danger)，
  /// 操作后 toast + 列表刷新（toggle 内部已重排/refresh）。
  void _showConversationContextMenu(
    BuildContext context,
    Conversation conversation,
  ) {
    final isPinned = conversation.isPinned;
    final isMuted = conversation.isMuted;

    final actions = <OkSheetAction>[
      OkSheetAction(
        label: isPinned ? '取消置顶'.tr : '置顶聊天'.tr,
        icon: isPinned ? Icons.push_pin : Icons.push_pin_outlined,
      ),
      OkSheetAction(
        label: isMuted ? '关闭免打扰'.tr : '消息免打扰'.tr,
        icon: isMuted ? Icons.notifications_active : Icons.notifications_off,
      ),
      // CH7W-031：标为已读（仅未读会话显示，对齐微信长按菜单）
      if (conversation.unreadCount > 0)
        OkSheetAction(label: '标为已读'.tr, icon: Icons.done_all),
      // ✅ 群聊信息入口（仅群聊显示）
      if (conversation.chatType == 2)
        OkSheetAction(label: '群聊信息'.tr, icon: Icons.group_outlined),
      OkSheetAction(
        label: '删除会话'.tr,
        icon: Icons.delete_outline,
        danger: true,
      ),
    ];

    OkSheet.showActions(context, title: '会话操作'.tr, actions: actions).then((index) {
      if (index == null || !context.mounted) return;
      final label = actions[index].label;
      // case 标签不允许非常量表达式（.tr 随语言变化），改 if/else 链；
      // label 与动作同源同语言，比较可靠
      if (label == '置顶聊天'.tr || label == '取消置顶'.tr) {
        controller.togglePin(conversation);
      } else if (label == '消息免打扰'.tr || label == '关闭免打扰'.tr) {
        controller.toggleMute(conversation);
      } else if (label == '标为已读'.tr) {
        controller.markAsRead(conversation);
      } else if (label == '群聊信息'.tr) {
        controller.openGroupInfo(conversation);
      } else if (label == '删除会话'.tr) {
        _showDeleteConfirmDialog(context, conversation);
      }
    });
  }

  /// 删除确认（照稿 confirmDelete：危险确认弹窗）
  Future<void> _showDeleteConfirmDialog(
    BuildContext context,
    Conversation conversation,
  ) async {
    final ok = await OkAlert.danger(
      context,
      title: '删除会话'.tr,
      // 走查9轮：服务端仅清会话元数据，聊天记录仍在（可经搜索找回）——
      // 文案不再误导「记录不可恢复」
      body: '删除后该会话将从列表移除'.tr,
      okLabel: '删除',
    );
    if (ok != true || !context.mounted) return;
    await _deleteConversationWithUndo(context, conversation);
  }

  // ==================== 删除与撤销（照稿 removeConv + snackbar 撤销） ====================

  /// 删除：服务端删除成功后弹「撤销」OkSnackbar（撤销按原下标插回）
  Future<void> _deleteConversationWithUndo(
    BuildContext context,
    Conversation conversation,
  ) async {
    final index = controller.conversationList.indexWhere(
      (c) => c.chatId == conversation.chatId,
    );
    final ok = await controller.deleteConversation(conversation);
    if (!ok || !context.mounted) return;
    _showUndoSnackbar(conversation, index);
  }

  /// 撤销 Snackbar（照稿 snackbar()：底部白卡 + 绿色「撤销」，3.5s）
  void _showUndoSnackbar(Conversation conversation, int index) {
    final name = _getConversationName(conversation);
    OkSnackbar.show('已删除「$name」', '撤销'.tr, () {
      controller.restoreConversation(conversation, index);
    });
  }
}
