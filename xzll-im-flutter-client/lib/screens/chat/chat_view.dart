import 'dart:async';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'dart:convert';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:file_picker/file_picker.dart';
import 'package:geolocator/geolocator.dart';
import 'package:geocoding/geocoding.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:video_thumbnail/video_thumbnail.dart';
import 'package:wechat_assets_picker/wechat_assets_picker.dart';
import 'package:xzll_im_flutter_client/models/domain/friend.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_capture_page.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_message_list_body.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/join_request_banner_policy.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/reverse_scroll_offset.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/message_content_summary.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/character_utils.dart';
import 'package:xzll_im_flutter_client/screens/chat/search_overlay.dart';
import 'package:xzll_im_flutter_client/widgets/network_status_banner.dart';
import 'package:xzll_im_flutter_client/widgets/assistant_entry_button.dart';
import 'package:xzll_im_flutter_client/screens/mine/stickers/sticker_codes.dart';
import 'package:xzll_im_flutter_client/screens/mine/stickers/sticker_scope.dart';
import 'package:xzll_im_flutter_client/widgets/emoji/emoji_picker_widget.dart';
import 'package:xzll_im_flutter_client/widgets/voice/voice_recorder_bar.dart';
import 'package:xzll_im_flutter_client/widgets/group/member_selector.dart';
import 'package:xzll_im_flutter_client/widgets/group/group_avatar.dart';
import 'package:xzll_im_flutter_client/services/user_info_service.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/screens/chat/forward_message_view.dart';
import 'package:xzll_im_flutter_client/services/chat_background_service.dart';
import 'package:xzll_im_flutter_client/services/conversation_service.dart';
import 'package:xzll_im_flutter_client/services/media_preprocess_service.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/widgets/media_send_asset_picker_delegate.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/chat_display_name.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_alert.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_sheet.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

class ChatView extends GetView<ChatLogic> {
  const ChatView({super.key});

  /// 会话头像 URL 解析（CH7W-065 收编 OkAvatar 后只解析网络 URL；
  /// 旧 _buildConversationAvatar 的 assets/ 分支无数据源——
  /// targetUserAvatar/headImage 均来自后端 enrich 的 URL，随影子删除）
  String? _conversationAvatarUrl(String? raw) =>
      (raw != null && raw.startsWith('http')) ? raw : null;

  static String? _extractImageUrl(ChatMessage message) {
    if (message.type != MessageType.image.code) {
      return null;
    }

    try {
      final data = json.decode(message.content);
      if (data is Map<String, dynamic>) {
        return (data['url'] as String?) ??
            (data['thumbnailUrl'] as String?) ??
            (data['fileUrl'] as String?);
      }
    } catch (_) {
      // 非JSON内容时回退到原始内容
      debug('消息内容非 JSON，回退原文');
    }

    return message.content;
  }

  @override
  Widget build(BuildContext context) {
    // 兜底：ChatBinding 每次 push 强制重建（force delete 旧实例），栈下旧 chat
    // 页面在其后 rebuild 时实例已被删除——补一个实例防 GetView.controller
    // find 不到红屏（新实例读自己路由的 arguments，会话正确恢复）。
    if (!Get.isRegistered<ChatLogic>()) {
      Get.put(ChatLogic());
    }
    // 加载当前会话的聊天背景
    // 防御式查找：服务缺失（异常环境）时跳过背景加载，绝不让 build 抛错
    // （release 包 build 异常 = 整页灰屏，2026-09-20 web 端实锤过一次）
    final chatId = controller.conversation.chatId ?? '';
    if (chatId.isNotEmpty && Get.isRegistered<ChatBackgroundService>()) {
      Get.find<ChatBackgroundService>().loadChatBackground(chatId);
    }

    return Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        title: Obx(() {
          if (controller.isMultiSelectMode.value) {
            return Text(
              '已选 @n 条'.trParams({'n': '${controller.selectedMsgIds.length}'}),
            );
          }
          return controller.isGroupChat
              ? _buildGroupTitle(controller)
              : _buildC2CTitle(controller);
        }),
        // 聊天页品牌色变体（按稿 2.2：primary 底 + 白字白图标）
        backgroundColor: OkColors.primary,
        foregroundColor: Colors.white,
        actions: [
          Obx(() {
            if (controller.isMultiSelectMode.value) {
              return IconButton(
                icon: const Icon(Icons.close),
                tooltip: '取消多选'.tr,
                onPressed: controller.exitMultiSelectMode,
              );
            }
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // NP-08：原先「视频 + 语音」两个图标把长标题挤成「测…」；
                // 对齐微信基准收拢为一个通话入口（点按弹 音频/视频 选择），
                // 标题区省出约 48px。群聊仍走选人分支（feat-call-group）。
                IconButton(
                  icon: const Icon(Icons.call),
                  tooltip: controller.isGroupChat
                      ? '发起群通话'.tr
                      : '发起通话'.tr,
                  onPressed: () => _showCallTypeSheet(context, controller),
                ),
                IconButton(
                  icon: const Icon(Icons.search),
                  onPressed: () {
                    controller.toggleSearch();
                  },
                ),
                // 第12章：消息助手个人面板（结果仅本人可见，不进会话）
                // E-UX：带未完成待办数徽标——待办入口不再藏在面板第三个 tab
                AssistantEntryButton(chatId: controller.effectiveChatId),
                // 更多按钮（照稿 chatMore）：聊天设置 sheet（置顶/免打扰/背景/清空）
                IconButton(
                  icon: const Icon(Icons.more_vert),
                  tooltip: '聊天设置'.tr,
                  onPressed: () => _showChatSettingsSheet(context),
                ),
              ],
            );
          }),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              // ✅ 网络状态横幅
              const NetworkStatusBanner(),
              // 群广场审核制：群主/管理员可见的待审申请横条（可关闭，进审批页）
              Obx(() {
                if (!JoinRequestBannerPolicy.shouldShow(
                  pendingCount: controller.joinRequestCount.value,
                  isOwner: controller.isGroupOwner.value,
                  isAdmin: controller.isGroupAdmin.value,
                  dismissed: controller.joinBannerDismissed.value,
                )) {
                  return const SizedBox.shrink();
                }
                return ChatJoinRequestBanner(
                  count: controller.joinRequestCount.value,
                  onOpen: controller.openJoinRequests,
                  onClose: controller.dismissJoinBanner,
                );
              }),
              // 群公告条（照稿 .notice：浅绿底+喇叭+省略号+chev，点击进群公告页）
              Obx(() {
                final notice = controller.groupNotice.value;
                if (!controller.isGroupChat || notice.isEmpty) {
                  return const SizedBox.shrink();
                }
                return GestureDetector(
                  onTap: () => Get.toNamed(
                    RouterName.groupNotice,
                    arguments: {
                      'groupId': controller.conversation.groupId,
                      'conversation': controller.conversation,
                      'notice': notice,
                    },
                  ),
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: OkSpacing.s16,
                      vertical: 9,
                    ),
                    decoration: const BoxDecoration(
                      color: OkColors.primarySoft,
                      border: Border(
                        bottom: BorderSide(color: OkColors.divider, width: 0.5),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.campaign_outlined,
                          size: 15,
                          color: OkColors.primaryInk,
                        ),
                        const SizedBox(width: OkSpacing.s8),
                        Expanded(
                          child: Text(
                            notice,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              color: OkColors.primaryInk,
                            ),
                          ),
                        ),
                        const Icon(
                          Icons.chevron_right,
                          size: 13,
                          color: OkColors.primaryInk,
                        ),
                      ],
                    ),
                  ),
                );
              }),
              // 输入状态提示（按稿：悬浮白卡 + 三点动画 + 文案）
              Obx(() {
                final isTyping = controller.isOtherTyping.value;
                if (!isTyping) return const SizedBox.shrink();
                return Container(
                  margin: const EdgeInsets.fromLTRB(
                    OkSpacing.s16,
                    OkSpacing.s8,
                    OkSpacing.s16,
                    0,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: OkColors.surface,
                    borderRadius: BorderRadius.circular(OkRadius.r8),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.06),
                        offset: const Offset(0, 2),
                        blurRadius: 10,
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      const _TypingDots(),
                      const SizedBox(width: OkSpacing.s8),
                      Text(
                        '对方正在输入…'.tr,
                        style: const TextStyle(
                          fontSize: 12,
                          color: OkColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                );
              }),
              Expanded(
                child: Container(
                  decoration: Get.isRegistered<ChatBackgroundService>()
                      ? Get.find<ChatBackgroundService>().getBackgroundDecoration()
                      : null,
                  child: Obx(() {
                    if (controller.messages.isEmpty) {
                      return Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            controller.isGroupChat
                                ? Obx(
                                    () => GroupAvatar(
                                      groupAvatarUrl:
                                          controller.conversation.groupAvatar,
                                      memberAvatarUrls: controller
                                          .groupMemberAvatars
                                          .values
                                          .take(9)
                                          .toList(),
                                      size: 80,
                                      borderRadius: 12,
                                    ),
                                  )
                                // CH7W-065：空态头像影子收编 OkAvatar，
                                // 尺寸 80→归档 xxl(64)（全库档位收敛），
                                // 取色/无图兜底统一走组件内 avatarColorFor
                                : OkAvatar(
                                    name: controller.conversation.name,
                                    imageUrl: _conversationAvatarUrl(
                                      controller
                                              .conversation
                                              .targetUserAvatar ??
                                          controller.conversation.headImage,
                                    ),
                                    size: OkAvatarSize.xxl,
                                  ),
                            const SizedBox(height: OkSpacing.s16),
                            Text(
                              // PP-149：与 AppBar 同链路解析展示名，裸 ID 不作展示名
                              () {
                                final t = controller.targetUserInfo.value;
                                return chatEmptyDisplayName(
                                  userFullName: t?.userFullName,
                                  userName: t?.userName,
                                  targetUserName:
                                      controller.conversation.targetUserName,
                                  name: controller.conversation.name,
                                  targetUserId:
                                      controller.conversation.targetUserId,
                                );
                              }(),
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w600,
                                color: OkColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: OkSpacing.s8),
                            Text(
                              '开始聊天吧，发送第一条消息'.tr,
                              style: const TextStyle(
                                fontSize: 13,
                                color: OkColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      );
                    }

                    return ChatMessageListBody(
                      controller: controller,
                      onLongPressMessage: (ctx, msg) =>
                          _showMessageContextMenu(ctx, msg),
                      onReplyQuoteTap: (msg) => _scrollToReplyMessage(msg),
                      extractImageUrl: ChatView._extractImageUrl,
                      onTapMessage: controller.toggleMessageSelection,
                    );
                  }),
                ), // Container
              ),
              // 多选转发操作栏（逐条/合并转发）
              _buildMultiSelectActionBar(context),
              // 引用回复摘要条
              _buildReplyBar(),
              // @成员选择器
              _buildMemberSelectorPanel(),
              _buildInputArea(context), // 传递context用于获取底部安全区域
              // 表情面板（在输入框下方展开）
              _buildEmojiPanel(context),
              // 附件面板（在输入框下方展开）
              _buildAttachmentPanel(),
            ],
          ),
          // ✅ 搜索覆盖层（搜索模式下覆盖整个 body）
          // 用 Stack + Positioned.fill 给 SearchOverlay 紧约束（有界高度 = 整个
          // body），根治「Column 无界高度子组件 + 内部 Expanded」的布局崩溃
          // （RenderFlex children have non-zero flex but incoming height
          // constraints are unbounded）。Obx 范围最小，只包搜索层。
          Obx(
            () => controller.isSearchMode.value
                ? Positioned.fill(child: SearchOverlay(controller: controller))
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  // 搜索覆盖层已抽离为独立 StatefulWidget：lib/screens/chat/search_overlay.dart
  // （根治点击搜索结果触发 _owner != null 红屏，详见该文件头注释）。

  // ==================== 引用回复摘要条 ====================

  Widget _buildReplyBar() {
    return Obx(() {
      final replyingTo = controller.replyingToMessage.value;
      if (replyingTo == null) return const SizedBox.shrink();

      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: OkColors.bgNav,
          border: const Border(top: BorderSide(color: OkColors.divider)),
        ),
        child: Row(
          children: [
            Container(
              width: 3,
              height: 32,
              decoration: BoxDecoration(
                color: OkColors.primary,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '回复'.tr,
                    style: TextStyle(
                      fontSize: 11,
                      color: OkColors.primaryDeep,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Builder(
                    builder: (_) {
                      // 引用条按真实形态摘要展示（图片/语音/文件各显其形），不泄漏原始 JSON
                      final preview = messageContentSummary(
                        replyingTo.content,
                        replyingTo.type,
                      );
                      return Text(
                        // CH7W-018：按用户感知字符截断，emoji 边界不产生半个字符
                        truncateChars(preview, 40),
                        style: const TextStyle(
                          fontSize: 13,
                          color: OkColors.textSecondary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      );
                    },
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close, size: 18),
              onPressed: () => controller.cancelReply(),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
            ),
          ],
        ),
      );
    });
  }

  // ==================== 长按消息菜单（照稿 showSheet「消息操作」） ====================

  /// 长按 420ms 弹消息操作（照稿 wireBubbles）：表情回应（二级 sheet 6 emoji）/
  /// 回复 / 转发 / 多选 / 收藏 / 复制 / 撤回 / 删除(danger)。
  /// reaction 仅本地闭环（controller.messageReactions），不进协议。
  void _showMessageContextMenu(BuildContext context, ChatMessage message) {
    final isFav = controller.favoriteMessageIds.contains(message.msgId);
    final isMergeForward = message.type == MessageType.mergeForward.code;

    final actions = <OkSheetAction>[
      OkSheetAction(label: '表情回应'.tr, icon: Icons.emoji_emotions_outlined),
      OkSheetAction(label: '回复'.tr, icon: Icons.reply_outlined),
      OkSheetAction(
        label: isMergeForward
            ? '聊天记录暂不支持转发'.tr
            : '转发'.tr,
        icon: Icons.forward_outlined,
      ),
      OkSheetAction(label: '多选'.tr, icon: Icons.checklist),
      OkSheetAction(
        label: isFav ? '取消收藏'.tr : '收藏'.tr,
        icon: isFav ? Icons.star : Icons.star_border,
      ),
      OkSheetAction(label: '复制'.tr, icon: Icons.copy_outlined),
      if (controller.canWithdrawMessage(message))
        OkSheetAction(label: '撤回'.tr, icon: Icons.undo_outlined),
      OkSheetAction(
        label: '删除'.tr,
        icon: Icons.delete_outline,
        danger: true,
      ),
    ];

    OkSheet.showActions(context, title: '消息操作'.tr, actions: actions).then((index) {
      if (index == null || !context.mounted) return;
      final label = actions[index].label;
      if (label == '表情回应'.tr) {
        _showReactionPicker(context, message);
      } else if (label == '回复'.tr) {
        controller.setReplyingTo(message);
      } else if (label == '转发'.tr) {
        ForwardMessageView.show(context, message: message);
      } else if (label == '多选'.tr) {
        controller.enterMultiSelectMode();
      } else if (label == '收藏'.tr || label == '取消收藏'.tr) {
        controller.toggleFavorite(message.msgId);
      } else if (label == '复制'.tr) {
        // 复制消息内容：非文字消息复制真实形态摘要（如 [图片]/[文件] 文件名），不泄漏原始 JSON
        Clipboard.setData(
          ClipboardData(
            text: messageContentSummary(message.content, message.type),
          ),
        );
        OkToast.showToast('已复制'.tr, showIcon: false);
      } else if (label == '撤回'.tr) {
        controller.withdrawMessage(message);
      } else if (label == '删除'.tr) {
        // 本地移除该条消息（照稿 del：msg.remove()，仅展示层）
        controller.removeLocalMessage(message);
        OkToast.showToast('已删除'.tr, showIcon: false);
      }
    });
  }

  /// 二级 sheet：选择表情回应（照稿 👍❤️😂😮😢🎉）
  void _showReactionPicker(BuildContext context, ChatMessage message) {
    const emojis = ['👍', '❤️', '😂', '😮', '😢', '🎉'];
    OkSheet.showActions(
      context,
      title: '选择回应'.tr,
      actions: [for (final e in emojis) OkSheetAction(label: e)],
    ).then((index) {
      if (index == null) return;
      controller.addMessageReaction(message, emojis[index]);
      OkToast.showToast(
        '已回应 @e'.trParams({'e': emojis[index]}),
        showIcon: false,
      );
    });
  }

  // ==================== 聊天设置（照稿 chatMore「聊天设置」sheet） ====================

  /// 更多按钮 sheet：置顶聊天/消息免打扰/聊天背景/清空聊天记录(danger)
  /// NP-08：通话类型选择（单入口 → 音频/视频）。
  /// 群聊走选人分支（feat-call-group），单聊直发信令。
  void _showCallTypeSheet(BuildContext context, ChatLogic controller) {
    OkSheet.showActions(context, title: '发起通话'.tr, actions: [
      OkSheetAction(label: '视频通话'.tr),
      OkSheetAction(label: '语音通话'.tr),
    ]).then((index) {
      if (index == null) return;
      final mediaType = index == 0 ? 1 : 2;
      if (controller.isGroupChat) {
        controller.showGroupCallMemberPicker(mediaType: mediaType);
      } else {
        controller.initiateCall(mediaType: mediaType);
      }
    });
  }

  void _showChatSettingsSheet(BuildContext context) {
    final actions = <OkSheetAction>[
      OkSheetAction(
        label: controller.isChatPinned.value ? '取消置顶'.tr : '置顶聊天'.tr,
        icon: Icons.push_pin_outlined,
      ),
      OkSheetAction(
        label: controller.isChatMuted.value ? '关闭免打扰'.tr : '消息免打扰'.tr,
        icon: Icons.notifications_off_outlined,
      ),
      OkSheetAction(label: '聊天背景'.tr, icon: Icons.image_outlined),
      OkSheetAction(
        label: '清空聊天记录'.tr,
        icon: Icons.delete_outline,
        danger: true,
      ),
    ];
    OkSheet.showActions(context, title: '聊天设置'.tr, actions: actions).then((
      index,
    ) async {
      if (index == null || !context.mounted) return;
      switch (index) {
        // PP-092：搜索/收藏等入口的手拼会话没有 chatId，置顶/免打扰存不下——
        // 不能弹「已置顶」假成功
        case 0:
          if (controller.toggleChatPin()) {
            OkToast.showToast(
              controller.isChatPinned.value ? '已置顶'.tr : '已取消置顶'.tr,
              showIcon: false,
            );
          } else {
            OkToast.showToast('该会话暂不支持置顶'.tr, err: true, showIcon: false);
          }
        case 1:
          if (controller.toggleChatMute()) {
            OkToast.showToast(
              controller.isChatMuted.value ? '已开启免打扰'.tr : '已关闭免打扰'.tr,
              showIcon: false,
            );
          } else {
            OkToast.showToast('该会话暂不支持免打扰'.tr, err: true, showIcon: false);
          }
        case 2:
          Get.toNamed(RouterName.deco);
        case 3:
          final ok = await OkAlert.danger(
            context,
            title: '清空聊天记录'.tr,
            body: '清空后不可恢复，确定清空吗？'.tr,
            okLabel: '清空'.tr,
          );
          if (ok == true) {
            // PP-072：await 真实结果再反馈——失败时控制器已给出提示，
            // 这里不能再无条件弹「已清空」（否则两条矛盾提示并存）。
            final serverOk = await controller.clearChatRecords();
            if (serverOk) {
              OkToast.showToast('聊天记录已清空'.tr, showIcon: false);
            }
          }
      }
    });
  }

  // ==================== 引用回复跳转 ====================

  /// 点击引用回复条时，滚动到被引用的消息位置。
  ///
  /// fix-client-ui-quality：滚动包进 PostFrameCallback 拆帧，避免与点击/引用条
  /// 状态变化触发的 rebuild 同帧叠加。offset 仍按估算高度，精度留待真机验证。
  void _scrollToReplyMessage(ChatMessage message) {
    final replyToMsgId = message.replyToMsgId;
    if (replyToMsgId == null || replyToMsgId.isEmpty) return;

    // E-UX（2026-10-07）：委托 jumpToMessage——复用锚点拉取（includeAnchor 把
    // 远历史目标带回列表）+ 迭代逼近滚动 + 主色高亮。原实现仅本地查找+80px 估算，
    // 目标在历史深处时 toast「不在当前聊天记录」或滚错位置，且无高亮。
    controller.jumpToMessage(replyToMsgId);
  }

  /// 合并转发对话框 - 选择目标会话后合并转发消息
  void _showMergeForwardDialog(
    BuildContext context,
    List<ChatMessage> messages,
  ) {
    if (messages.isEmpty) return;

    // 将消息列表转为合并转发格式
    final mergeMessages = messages
        .map(
          (m) => {
            'nickname': m.fromUserId.isNotEmpty ? m.fromUserId : '未知用户',
            'content': m.content,
            'msgType': m.type,
          },
        )
        .toList();

    final mergeContent = jsonEncode({
      'title': '聊天记录',
      'msgCount': messages.length,
      'messages': mergeMessages,
    });

    // 弹出底部选择器让用户选择转发目标
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        ),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.6,
        ),
        child: _MergeForwardConversationList(
          mergeContent: mergeContent,
          messages: messages,
        ),
      ),
    );
  }

  /// 多选转发操作栏：逐条转发 / 合并转发 / 取消
  Widget _buildMultiSelectActionBar(BuildContext context) {
    return Obx(() {
      if (!controller.isMultiSelectMode.value) {
        return const SizedBox.shrink();
      }
      final count = controller.selectedMsgIds.length;
      return Container(
        color: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
            Text(
              count == 0
                  ? '请选择消息'.tr
                  : '已选 @n 条'.trParams({'n': '$count'}),
              style: const TextStyle(fontSize: 13, color: Colors.black54),
            ),
            const Spacer(),
            TextButton(
              onPressed: count == 0
                  ? null
                  : () {
                      final msgs = controller.selectedMessages;
                      controller.exitMultiSelectMode();
                      ForwardMessageView.show(context, messages: msgs);
                    },
              child: Text('逐条转发'.tr),
            ),
            TextButton(
              onPressed: count == 0
                  ? null
                  : () {
                      final msgs = controller.selectedMessages;
                      controller.exitMultiSelectMode();
                      _showMergeForwardDialog(context, msgs);
                    },
              child: Text('合并转发'.tr),
            ),
            TextButton(
              onPressed: controller.exitMultiSelectMode,
              child: Text('取消'.tr),
            ),
          ],
        ),
      );
    });
  }

  Widget _buildInputArea(BuildContext context) {
    // 群聊已退出/已解散/被禁言时，显示提示文案替代输入框
    // feat-group-permissions：文案按禁言态推断（单人禁言/全员禁言/兜底）
    return Obx(() {
      // 进会话首帧：群状态校验完成前渲染占位，避免“可输入→全员禁言”闪烁
      if (!controller.groupStatusReady.value) {
        // 固定高度透明占位：不渲染输入框但保持布局高度，避免输入框“弹跳”出现
        return const SafeArea(
          top: false,
          child: SizedBox(height: 56, child: ColoredBox(color: OkColors.bgNav)),
        );
      }
      if (!controller.canSendMessage.value) {
        return SafeArea(
          top: false,
          child: Container(
            decoration: const BoxDecoration(
              color: OkColors.bgNav,
              border: Border(
                top: BorderSide(color: OkColors.divider, width: 0.5),
              ),
            ),
            padding: const EdgeInsets.symmetric(
              horizontal: OkSpacing.s16,
              vertical: 14,
            ),
            child: Text(
              controller.disabledInputHint,
              style: const TextStyle(
                color: OkColors.textTertiary,
                fontSize: 14,
              ),
              textAlign: TextAlign.center,
            ),
          ),
        );
      }
      return _buildEditableInputArea(context);
    });
  }

  Widget _buildEditableInputArea(BuildContext context) {
    // CH7W-068：表情/附件面板打开时输入栏让出底部安全区——否则 22px 手势区
    // 内边距夹在输入框与面板之间，成为「表情与输入框间距太大」的留白带
    // （面板 tab 栏自带 SafeArea，负责贴合屏幕底）。处于外层 Obx 内，读
    // .value 即响应式。
    final panelOpen =
        controller.showEmojiPanel.value || controller.showAttachmentPanel.value;
    return SafeArea(
      top: false,
      bottom: !panelOpen,
      child: Container(
        decoration: const BoxDecoration(
          color: OkColors.bgNav,
          border: Border(top: BorderSide(color: OkColors.divider, width: 0.5)),
        ),
        // CH7W-063：底部 10→6 与顶部对称——旧不对称值把输入栏到表情面板
        // 首行撑出一截空隙（「间距太大」观感的另一来源）
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
        child: Obx(() {
          final hasText = controller.hasInputText.value;
          if (controller.isVoiceMode.value) {
            return Row(
              children: [
                _inputBarIcon(Icons.keyboard, () {
                  controller.isVoiceMode.value = false;
                  controller.showEmojiPanel.value = false;
                  controller.showAttachmentPanel.value = false;
                }),
                Expanded(
                  child: VoiceRecorderBar(
                    onVoiceRecorded: (filePath, duration) {
                      controller.sendVoiceMessage(filePath, duration: duration);
                    },
                  ),
                ),
                _inputBarIcon(Icons.emoji_emotions_outlined, () {
                  controller.showEmojiPanel.toggle();
                  controller.isVoiceMode.value = false;
                  FocusScope.of(context).unfocus();
                }),
                _inputBarIcon(Icons.add_circle_outline, () {
                  controller.showAttachmentPanel.toggle();
                  controller.showEmojiPanel.value = false;
                  FocusScope.of(context).unfocus();
                }),
              ],
            );
          }
          // 微信风格：语音 | 输入框 | 表情 | +号或发送
          return Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _inputBarIcon(Icons.mic_none_outlined, () {
                controller.isVoiceMode.value = true;
                controller.showEmojiPanel.value = false;
                controller.showAttachmentPanel.value = false;
                FocusScope.of(context).unfocus();
              }),
              Expanded(
                child: Container(
                  constraints: const BoxConstraints(
                    minHeight: 36,
                    maxHeight: 120,
                  ),
                  decoration: BoxDecoration(
                    color: OkColors.surface,
                    borderRadius: BorderRadius.circular(OkRadius.r4),
                  ),
                  child: TextField(
                    key: const ValueKey('chat_input'),
                    controller: controller.textController,
                    onTap: () {
                      controller.showAttachmentPanel.value = false;
                      controller.showEmojiPanel.value = false;
                      controller.showMemberSelector.value = false;
                    },
                    onChanged: (value) {
                      controller.notifyTyping();
                      // CH7W-023：手动删除「@昵称」占位后同步清理 atMembers
                      controller.syncAtMembersWithText(value);
                      if (value.endsWith('@') &&
                          controller.conversation.chatType == 2) {
                        controller.showMemberSelector.value = true;
                      }
                    },
                    decoration: InputDecoration(
                      hintText: '输入消息…'.tr,
                      hintStyle: const TextStyle(
                        color: OkColors.textTertiary,
                        fontSize: 15,
                      ),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      isCollapsed: true,
                    ),
                    style: const TextStyle(fontSize: 15),
                    maxLines: null,
                    minLines: 1,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendMessage(),
                  ),
                ),
              ),
              _inputBarIcon(Icons.emoji_emotions_outlined, () {
                controller.showEmojiPanel.toggle();
                controller.showAttachmentPanel.value = false;
                controller.showMemberSelector.value = false;
                FocusScope.of(context).unfocus();
              }),
              // +号 / 发送按钮（按稿 syncSend：有文字时 + 号变「发送」文字按钮，primary 底白字）
              hasText
                  ? GestureDetector(
                      key: const ValueKey('send_button'),
                      onTap: _sendMessage,
                      child: Container(
                        height: 33,
                        padding: const EdgeInsets.symmetric(horizontal: 15),
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: OkColors.primary,
                          borderRadius: BorderRadius.circular(OkRadius.r6),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '发送'.tr,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    )
                  : _inputBarIcon(Icons.add_circle_outline, () {
                      controller.showAttachmentPanel.toggle();
                      controller.showEmojiPanel.value = false;
                      controller.showMemberSelector.value = false;
                      FocusScope.of(context).unfocus();
                    }),
            ],
          );
        }),
      ),
    );
  }

  Widget _inputBarIcon(IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Icon(icon, size: 26, color: OkColors.textPrimary),
      ),
    );
  }

  void _sendMessage() {
    final text = controller.textController.text.trim();
    if (text.isEmpty) return;
    // PP-081（P1）：在途时 sendTextMessage/sendReplyMessage 会被 isSending 守卫
    // 直接 return（静默丢弃），而原实现**无条件** clear 输入框 →
    // 媒体消息发送中（isSending 长时间置位）打的字一点发送就没了。
    // 在途时保留输入并给出反馈，等上一条发完再发。
    if (controller.isSending.value) {
      OkToast.showToast('上一条消息发送中，请稍候'.tr, showIcon: false);
      return;
    }
    // 检查是否有引用回复
    if (controller.replyingToMessage.value != null) {
      controller.sendReplyMessage(text);
    } else {
      controller.sendTextMessage(text);
    }
    controller.textController.clear();
  }

  /// 附件选择面板（按稿：相册/拍摄/文件/位置 4 项，彩色图标块）
  Widget _buildAttachmentPanel() {
    return Obx(
      () => AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        height: controller.showAttachmentPanel.value ? 220 : 0,
        curve: Curves.easeInOut,
        child: Container(
          decoration: const BoxDecoration(
            color: OkColors.bgNav,
            border: Border(
              top: BorderSide(color: OkColors.divider, width: 0.5),
            ),
          ),
          child: ClipRect(
            child: GridView.count(
              crossAxisCount: 4,
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              mainAxisSpacing: 10,
              crossAxisSpacing: 12,
              childAspectRatio: 0.9,
              children: [
                _buildAttachmentItem(
                  Icons.photo_library,
                  '相册'.tr,
                  OkColors.iconBlue,
                  () => _pickImageFromGallery(),
                ),
                _buildAttachmentItem(
                  Icons.camera_alt,
                  '拍摄'.tr,
                  OkColors.iconGold,
                  () => _openCapturePage(),
                ),
                _buildAttachmentItem(
                  Icons.insert_drive_file,
                  '文件'.tr,
                  OkColors.iconPurple,
                  () => _pickFile(),
                ),
                _buildAttachmentItem(
                  Icons.location_on,
                  '位置'.tr,
                  OkColors.iconPink,
                  () => _sendLocation(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 附件面板单项（彩色图标块：46 圆角方 + 标签 11 text-2，按稿 plus-grid）
  Widget _buildAttachmentItem(
    IconData icon,
    String label,
    Color iconColor,
    VoidCallback onTap,
  ) {
    return GestureDetector(
      onTap: () {
        controller.showAttachmentPanel.value = false;
        onTap.call();
      },
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: iconColor.withOpacity(0.14),
              borderRadius: BorderRadius.circular(OkRadius.r12),
            ),
            child: Icon(icon, size: 24, color: iconColor),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textScaler: TextScaler.noScaling,
            style: const TextStyle(fontSize: 11, color: OkColors.textSecondary),
          ),
        ],
      ),
    );
  }

  /// 表情面板
  Widget _buildEmojiPanel(BuildContext context) {
    return Obx(() {
      final open = controller.showEmojiPanel.value;
      final bottomInset = MediaQuery.of(context).padding.bottom;
      // 内容全高 = 网格 200 + tab 栏 48 + 外壳分割线 0.5 + tab 栏分割线 0.5（
      // 两处 Border(top: 0.5) 均计入内容高），+ 底部安全区。
      // 0.5 缺失 = 稳态恒差半像素 → 斑马纹常驻面板底部（真机「导航栏斑马线」）。
      const contentBase = 249.0;
      // CH7W-066 黄黑斑马纹根治（真机 logcat：overflowed by 270px）：面板内容
      // 恒定需要全高，而此前的内容被外层 tight 帧高挤压——收起态(高 0)与展开
      // 动画中间帧逐帧 RenderFlex overflow。修法三件套：
      // ① ClipRect 外置常开（裁切揭示）② 收起态不挂子树（child null）
      // ③ OverflowBox 固定全高——动画任意帧子树都按完整高度布局，零溢出。
      // CH7W-059：高度 288 → 248（网格 200 + tab 栏 48）保持不变。
      return ClipRect(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          height: open ? contentBase + bottomInset : 0,
          curve: Curves.easeInOut,
          child: open
              ? OverflowBox(
                  alignment: Alignment.bottomCenter,
                  minHeight: contentBase + bottomInset,
                  maxHeight: contentBase + bottomInset,
                  child: Container(
                    decoration: const BoxDecoration(
                      color: OkColors.bgNav,
                      border: Border(
                        top: BorderSide(color: OkColors.divider, width: 0.5),
                      ),
                    ),
                    child: EmojiPickerWidget(
                      // 走查 8 轮：大表情分区点击直接发送（走 ChatLogic 注册的
                      // StickerScope 回调，与「我的-表情」同一条发送链路）
                      onStickerSelected: (emoji) => StickerScope.sendToCurrent(
                        buildStickerMessage(emoji),
                      ),
                      onEmojiSelected: (emoji) {
                        // 插入表情到输入框
                        final text = controller.textController.text;
                        final sel = controller.textController.selection;
                        final newText = sel.start >= 0
                            ? text.replaceRange(sel.start, sel.end, emoji)
                            : text + emoji;
                        controller.textController.text = newText;
                        controller.textController.selection =
                            TextSelection.collapsed(
                              offset:
                                  (sel.start >= 0 ? sel.start : text.length) +
                                  emoji.length,
                            );
                      },
                      onBackspacePressed: () {
                        // CH7W-019：按用户感知字符删一个完整 emoji，不产生半个字符
                        final text = controller.textController.text;
                        if (text.isNotEmpty) {
                          controller.textController.text = deleteLastChar(text);
                          controller.textController.selection =
                              TextSelection.collapsed(
                                offset: controller.textController.text.length,
                              );
                        }
                      },
                    ),
                  ),
                )
              : null,
        ),
      );
    });
  }

  /// @成员选择器面板
  Widget _buildMemberSelectorPanel() {
    return Obx(() {
      if (!controller.showMemberSelector.value) return const SizedBox.shrink();
      // 仅群聊显示
      if (controller.conversation.chatType != 2) return const SizedBox.shrink();

      final groupId = controller.conversation.groupId ?? '';
      return AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        height: 240,
        curve: Curves.easeInOut,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border(
              top: BorderSide(color: Colors.grey.shade300, width: 1),
            ),
          ),
          child: GroupMemberSelector(
            groupId: groupId,
            onMemberSelected: (userId, nickname) {
              controller.insertAtMember(userId, nickname);
            },
          ),
        ),
      );
    });
  }

  // ==================== 多媒体消息操作方法 ====================

  /// 从相册选择图片/视频
  Future<void> _pickImageFromGallery() async {
    try {
      final context = Get.context!;
      final locale = Localizations.maybeLocaleOf(context);
      final sendOriginalNotifier = ValueNotifier<bool>(false);
      const pickerConfig = AssetPickerConfig(
        maxAssets: 9,
        requestType: RequestType.common,
        themeColor: Color(0xFF07C160),
        textDelegate: AssetPickerTextDelegate(),
      );
      final permissionOption = PermissionRequestOption(
        androidPermission: AndroidPermission(
          type: pickerConfig.requestType,
          mediaLocation: false,
        ),
      );
      final permission = await AssetPicker.permissionCheck(
        requestOption: permissionOption,
      );
      if (!context.mounted) {
        sendOriginalNotifier.dispose();
        return;
      }
      final provider = DefaultAssetPickerProvider(
        maxAssets: pickerConfig.maxAssets,
        pageSize: pickerConfig.pageSize,
        pathThumbnailSize: pickerConfig.pathThumbnailSize,
        selectedAssets: pickerConfig.selectedAssets,
        requestType: pickerConfig.requestType,
        sortPathDelegate: pickerConfig.sortPathDelegate,
        filterOptions: pickerConfig.filterOptions,
      );
      final assets =
          await AssetPicker.pickAssetsWithDelegate<
            AssetEntity,
            AssetPathEntity,
            DefaultAssetPickerProvider
          >(
            context,
            permissionRequestOption: permissionOption,
            delegate: MediaSendAssetPickerDelegate(
              provider: provider,
              initialPermission: permission,
              gridCount: pickerConfig.gridCount,
              pickerTheme: pickerConfig.pickerTheme,
              gridThumbnailSize: pickerConfig.gridThumbnailSize,
              previewThumbnailSize: pickerConfig.previewThumbnailSize,
              specialPickerType: pickerConfig.specialPickerType,
              themeColor: pickerConfig.themeColor,
              textDelegate: pickerConfig.textDelegate,
              locale: locale,
              sendOriginalNotifier: sendOriginalNotifier,
            ),
          );
      final sendOriginal = sendOriginalNotifier.value;
      sendOriginalNotifier.dispose();

      if (assets == null || assets.isEmpty) return;

      for (final asset in assets) {
        final file = await asset.file;
        if (file == null) continue;

        if (asset.type == AssetType.video) {
          final duration = asset.duration;
          final thumbnailPath = await _generateVideoThumbnail(file.path);
          await controller.sendVideoMessage(
            file.path,
            duration: duration,
            thumbnailPath: thumbnailPath,
            quality: sendOriginal
                ? MediaSendQuality.original
                : MediaSendQuality.compressed,
          );
        } else if (asset.type == AssetType.image) {
          await controller.sendImageMessage(
            file.path,
            quality: sendOriginal
                ? MediaSendQuality.original
                : MediaSendQuality.compressed,
          );
        }
      }
    } catch (e, s) {
      Get.snackbar('错误'.tr, '选择相册失败: @e'.trParams({'e': '$e'}),
          snackPosition: SnackPosition.TOP);
    }
  }

  /// 拍摄图片/视频
  Future<void> _openCapturePage() async {
    try {
      final result = await Navigator.of(Get.context!).push<ChatCaptureResult>(
        MaterialPageRoute(builder: (_) => const ChatCapturePage()),
      );

      if (result == null) return;

      if (result.type == ChatCaptureType.image) {
        await controller.sendImageMessage(result.path);
      } else {
        final thumbnailPath = await _generateVideoThumbnail(result.path);
        await controller.sendVideoMessage(
          result.path,
          duration: result.duration,
          thumbnailPath: thumbnailPath,
        );
      }
    } catch (e, s) {
      Get.snackbar('错误'.tr, '拍摄失败: @e'.trParams({'e': '$e'}),
          snackPosition: SnackPosition.TOP);
    }
  }

  Future<String?> _generateVideoThumbnail(String videoPath) async {
    try {
      final path = await VideoThumbnail.thumbnailFile(
        video: videoPath,
        imageFormat: ImageFormat.JPEG,
        maxWidth: 480,
        quality: 75,
      );
      debug(
        path != null ? '✅ 视频缩略图已生成: $path' : '⚠️ 视频缩略图生成返回 null: $videoPath',
      );
      return path;
    } catch (e, s) {
      debug('❌ 视频缩略图生成失败: $e');
      return null;
    }
  }

  /// 选择文件发送
  Future<void> _pickFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: false,
      );

      if (result != null && result.files.single.path != null) {
        final file = result.files.single;
        controller.sendFileMessageWithProgress(
          file.path!,
          fileName: file.name,
          fileSize: file.size,
        );
      }
    } catch (e, s) {
      Get.snackbar('错误'.tr, '选择文件失败: @e'.trParams({'e': '$e'}),
          snackPosition: SnackPosition.TOP);
    }
  }

  /// 发送当前位置
  Future<void> _sendLocation() async {
    try {
      // 检查位置权限
      var status = await Permission.locationWhenInUse.request();
      if (!status.isGranted) {
        Get.snackbar('提示'.tr, '需要位置权限才能发送位置'.tr,
            snackPosition: SnackPosition.TOP);
        return;
      }

      Get.snackbar(
        '定位中'.tr,
        '正在获取当前位置...'.tr,
        snackPosition: SnackPosition.TOP,
        duration: const Duration(seconds: 2),
      );

      // 获取当前位置
      final position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.medium,
        timeLimit: const Duration(seconds: 10),
      );

      // 反向地理编码获取地址
      String address = '未知位置';
      try {
        final placemarks = await placemarkFromCoordinates(
          position.latitude,
          position.longitude,
        );
        if (placemarks.isNotEmpty) {
          final place = placemarks.first;
          address =
              '${place.locality ?? ''}${place.subLocality ?? ''}${place.street ?? ''}';
          if (address.isEmpty) {
            address =
                '${position.latitude.toStringAsFixed(4)}, ${position.longitude.toStringAsFixed(4)}';
          }
        }
      } catch (_) {
        // 地理编码失败，使用坐标作为地址
        debug('地理编码失败，使用坐标作为地址');
        address =
            '${position.latitude.toStringAsFixed(4)}, ${position.longitude.toStringAsFixed(4)}';
      }

      controller.sendLocationMessage(
        latitude: position.latitude,
        longitude: position.longitude,
        address: address,
      );
    } catch (e, s) {
      Get.snackbar('错误'.tr, '获取位置失败: @e'.trParams({'e': '$e'}),
          snackPosition: SnackPosition.TOP);
    }
  }

  /// 群聊标题堆栈（照稿 chatTitleHTML：3 头像叠列 + 名称 + 「群聊 · N 位成员」）
  Widget _buildGroupTitle(ChatLogic controller) {
    final groupName =
        controller.conversation.groupName ??
        controller.conversation.name ??
        '群聊'.tr;
    final memberCount =
        controller.conversation.memberCount ??
        controller.groupMemberNames.length;
    // 3 头像叠列（照稿 .t-av：18px 方形、-5px 叠压、白描边）
    final avatars = controller.groupMemberAvatars.values.take(3).toList();
    // 走查实锤：裸 GestureDetector(deferToChild) 可点区只有 18px 头像条+两行
    // 小字，必须精准点中文字才进群信息。opaque + 垂直 padding 扩大热区。
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () =>
          Get.toNamed(RouterName.groupInfo, arguments: controller.conversation),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (avatars.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: OkSpacing.s8),
              child: SizedBox(
                height: 18,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final url in avatars)
                      Padding(
                        padding: const EdgeInsets.only(right: 2),
                        child: _TitleAvatar(url: url),
                      ),
                  ],
                ),
              ),
            ),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  groupName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (memberCount > 0)
                  // 照稿 t-sub：10px 副标题「群聊 · N 位成员」
                  Text(
                    '群聊 · @n 位成员'.trParams({'n': '$memberCount'}),
                    style: TextStyle(fontSize: 10, color: Colors.white70),
                  ),
              ],
            ),
          ),
        ],
        ),
      ),
    );
  }

  /// 单聊标题堆栈（照稿：头像 + 名称 + 状态行）
  Widget _buildC2CTitle(ChatLogic controller) {
    final targetUser = controller.targetUserInfo.value;
    final displayName =
        targetUser?.userFullName ??
        targetUser?.userName ??
        controller.conversation.name ??
        '未知用户'.tr;
    final avatar =
        targetUser?.headImage ??
        controller.conversation.targetUserAvatar ??
        controller.conversation.headImage ??
        '';
    // 照稿 t-title 可点：单聊标题 → 好友资料页（review P1：原裸 Row 无手势，
    // 点击标题「没反应」；与群标题 _buildGroupTitle → groupInfo 对称）。
    // 热区同群标题：opaque + 垂直 padding（走查实锤需精准点中文字）。
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Get.toNamed(
        RouterName.friendProfile,
        arguments: Friend(
          friendId:
              targetUser?.userId ?? controller.conversation.targetUserId ?? '',
          friendName: targetUser?.userName ?? controller.conversation.name,
          friendFullName: targetUser?.userFullName,
          friendAvatar: avatar,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (avatar.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: OkSpacing.s8),
              child: _TitleAvatar(url: avatar),
            ),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Obx(
                  () => Text(
                    controller.isOtherTyping.value ? '对方正在输入…'.tr : '',
                    style: const TextStyle(fontSize: 10, color: Colors.white70),
                  ),
                ),
              ],
            ),
          ),
        ],
        ),
      ),
    );
  }
}

/// 标题栏 18px 方形头像（照稿 .t-av：r5 圆角 + 35% 白描边）
class _TitleAvatar extends StatelessWidget {
  const _TitleAvatar({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: Colors.white.withOpacity(0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: url.startsWith('http')
          ? CachedNetworkImage(
              imageUrl: url,
              width: 18,
              height: 18,
              fit: BoxFit.cover,
            )
          : const ColoredBox(color: OkColors.primary),
    );
  }
}

/// 「对方正在输入」三点动画（按稿 typing dots：4px 圆点，错峰呼吸）
class _TypingDots extends StatefulWidget {
  const _TypingDots();

  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value;
        return Row(
          children: [
            for (final delay in const [0.0, 0.18, 0.36])
              Padding(
                padding: const EdgeInsets.only(right: 3),
                child: Opacity(
                  opacity: _dotOpacity((t + delay) % 1.0),
                  child: Container(
                    width: 4,
                    height: 4,
                    decoration: const BoxDecoration(
                      color: OkColors.textSecondary,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  /// 稿 @keyframes tp：0%/60%/100% 透明度 .25，30% 时 1.0
  double _dotOpacity(double t) {
    if (t < 0.3) {
      return 0.25 + (1.0 - 0.25) * (t / 0.3);
    }
    if (t < 0.6) {
      return 1.0 - (1.0 - 0.25) * ((t - 0.3) / 0.3);
    }
    return 0.25;
  }
}

/// 合并转发 - 会话选择列表组件
/// 从ConversationService加载会话列表供用户选择合并转发目标
class _MergeForwardConversationList extends StatefulWidget {
  final String mergeContent;
  final List<ChatMessage> messages;

  const _MergeForwardConversationList({
    required this.mergeContent,
    required this.messages,
  });

  @override
  State<_MergeForwardConversationList> createState() =>
      _MergeForwardConversationListState();
}

class _MergeForwardConversationListState
    extends State<_MergeForwardConversationList> {
  List<Conversation> _conversations = [];
  bool _isLoading = true;

  /// PP-079：合并转发选择器加载失败 → 失败态（原实现失败静默成「暂无会话」）
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _loadConversations();
  }

  Future<void> _loadConversations() async {
    try {
      final conversationService = ConversationService();
      final result = await conversationService.getConversationList(
        currentPage: 1,
        pageSize: 50,
      );
      if (mounted) {
        // PP-079：先判 success——原先直接 `result.data ?? []`，
        // 失败时被当成「空列表」渲染成「暂无会话」
        if (!result.success) {
          setState(() {
            _isLoading = false;
            _loadFailed = true;
          });
          return;
        }
        final enriched = await UserInfoService.enrichConversationsWithUserInfo(
          result.data ?? [],
        );
        if (!mounted) return;
        setState(() {
          _conversations = enriched;
          _isLoading = false;
        });
      }
    } catch (e, s) {
      debug('加载会话列表失败: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
          _loadFailed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Text(
                '合并转发'.tr,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(child: _buildList()),
      ],
    );
  }

  Widget _buildList() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_conversations.isEmpty) {
      // PP-079：加载失败不伪装成「暂无会话」（含 _loadFailed 后不能再是 const）
      return Center(
        child: Text(
          _loadFailed ? '会话列表加载失败'.tr : '暂无会话'.tr,
          style: TextStyle(color: _loadFailed ? OkColors.danger : Colors.grey),
        ),
      );
    }
    return ListView.builder(
      itemCount: _conversations.length,
      itemBuilder: (_, index) {
        final conv = _conversations[index];
        final displayName = conv.groupName ?? conv.targetUserName ?? conv.name;
        final displayAvatar =
            conv.groupAvatar ?? conv.targetUserAvatar ?? conv.headImage;
        return ListTile(
          // CH7W-065 收编：手搓 ClipRRect+Image.network+首字兜底 → OkAvatar
          // （取色/缓存/兜底统一走组件）
          leading: OkAvatar(
            name: displayName.isNotEmpty ? displayName : '未知会话'.tr,
            imageUrl: displayAvatar.startsWith('http') ? displayAvatar : null,
            size: OkAvatarSize.l,
          ),
          title: Text(
            displayName.isNotEmpty ? displayName : '未知会话'.tr,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () {
            Navigator.pop(context);
            final chatLogic = Get.find<ChatLogic>();
            final sourceChatId = chatLogic.conversation.chatId;
            final selectedMsgIds = widget.messages
                .map((m) => m.msgId)
                .where((id) => id.isNotEmpty)
                .toList();
            if (sourceChatId == null ||
                sourceChatId.isEmpty ||
                selectedMsgIds.isEmpty) {
              Get.snackbar(
                '提示'.tr,
                '缺少源会话信息，无法合并转发'.tr,
                duration: const Duration(seconds: 1),
              );
              return;
            }
            chatLogic.sendMergeForward(
              conv.chatId ?? '',
              widget.mergeContent,
              sourceChatId: sourceChatId,
              selectedMsgIds: selectedMsgIds,
            );
          },
        );
      },
    );
  }
}

/// 群聊页顶部「N 位用户申请加入群聊」横条（微信式：浅色横条 + chevron + 可关闭）。
/// 显示与否由 [JoinRequestBannerPolicy] 判定（controller 内存态关闭，本次会话不再出现）。
class ChatJoinRequestBanner extends StatelessWidget {
  const ChatJoinRequestBanner({
    super.key,
    required this.count,
    required this.onOpen,
    required this.onClose,
  });

  final int count;
  final VoidCallback onOpen;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: OkColors.primarySoft,
      child: InkWell(
        onTap: onOpen,
        child: Container(
          padding: const EdgeInsets.only(left: OkSpacing.s16),
          decoration: const BoxDecoration(
            border: Border(
              bottom: BorderSide(color: OkColors.divider, width: 0.5),
            ),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.person_add_alt_1_outlined,
                size: 15,
                color: OkColors.primaryInk,
              ),
              const SizedBox(width: OkSpacing.s8),
              Expanded(
                child: Text(
                  '@n 位用户申请加入群聊'.trParams({'n': '$count'}),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    color: OkColors.primaryInk,
                  ),
                ),
              ),
              const Icon(
                Icons.chevron_right,
                size: 14,
                color: OkColors.primaryInk,
              ),
              InkWell(
                onTap: onClose,
                child: const Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: OkSpacing.s12,
                    vertical: 9,
                  ),
                  child: Icon(
                    Icons.close,
                    size: 14,
                    color: OkColors.primaryInk,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
