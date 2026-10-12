import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/chat/forward_message_view.dart';
import 'package:xzll_im_flutter_client/screens/favorite/favorite_list_logic.dart';
import 'package:xzll_im_flutter_client/screens/favorite/favorite_message_mapper.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_page_states.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_sheet.dart';

/// 收藏页（照稿 s-favorites / renderFav：fav-row 类型彩色图标 + 内容两行 +
/// 来源人 + 时间；点击 → OkSheet：跳到来源聊天 / 转发给朋友 / 删除）。
class FavoriteListView extends StatefulWidget {
  const FavoriteListView({super.key});

  @override
  State<FavoriteListView> createState() => _FavoriteListViewState();
}

class _FavoriteListViewState extends State<FavoriteListView> {
  late final FavoriteListController controller;

  @override
  void initState() {
    super.initState();
    // GetX 可能复用旧 controller（smartManagement 场景下二次进页不重建、
    // onInit 不再触发，真机实锤「二次进入收藏页不再发任何解析请求」）——
    // 进页必跑一次 loadFavorites（含服务端同步 + 来源名解析），确定性刷新。
    controller = Get.isRegistered<FavoriteListController>()
        ? Get.find<FavoriteListController>()
        : Get.put(FavoriteListController());
    controller.loadFavorites();
  }

  @override
  Widget build(BuildContext context) {

    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        title: Text('收藏'.tr),
        backgroundColor: OkColors.bgNav,
        foregroundColor: OkColors.textPrimary,
        elevation: 0,
        centerTitle: true,
      ),
      body: Obx(() {
        // 走查9轮：加载失败显示失败态（原判定无 failed 分支，失败伪装成「还没有收藏」）
        final state = controller.isLoading.value &&
                controller.favoriteMessages.isEmpty
            ? OkPageState.loading
            : (controller.failed.value
                ? OkPageState.failed
                : (controller.favoriteMessages.isEmpty
                    ? OkPageState.empty
                    : OkPageState.normal));
        return OkPageStates(
          state: state,
          skeletonRows: 6,
          failedTitle: '加载失败'.tr,
          failedSubtitle: '请检查网络后重试'.tr,
          onRetry: controller.loadFavorites,
          empty: OkEmptyData(
            title: '还没有收藏'.tr,
            subtitle: '在聊天中长按消息可以收藏'.tr,
            icon: Icons.star_border,
          ),
          child: RefreshIndicator(
            onRefresh: controller.loadFavorites,
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification is ScrollEndNotification &&
                    notification.metrics.pixels >=
                        notification.metrics.maxScrollExtent * 0.8) {
                  controller.loadMore();
                }
                return false;
              },
              child: ListView.builder(
                itemCount: controller.favoriteMessages.length,
                itemBuilder: (context, index) {
                  final message = controller.favoriteMessages[index];
                  return _FavRow(
                    message: message,
                    controller: controller,
                    onTap: () => _showActions(context, controller, message),
                  );
                },
              ),
            ),
          ),
        );
      }),
    );
  }

  void _showActions(
      BuildContext context, FavoriteListController controller, dynamic message) async {
    final i = await OkSheet.showActions(
      context,
      title: '收藏内容'.tr,
      actions: [
        OkSheetAction(label: '跳到来源聊天'.tr, icon: Icons.chat_bubble_outline),
        OkSheetAction(label: '转发给朋友…'.tr, icon: Icons.share_outlined),
        OkSheetAction(label: '删除该收藏'.tr, icon: Icons.delete_outline, danger: true),
      ],
    );
    if (i == 0) {
      _goToSourceChat(message);
    } else if (i == 1) {
      ForwardMessageView.show(context, message: message);
    } else if (i == 2) {
      // 按服务端结果反馈（review P2：原无条件成功 toast 假成功）
      final ok = await controller.removeFavorite(message.msgId);
      OkToast.showToast(ok ? '已删除收藏'.tr : '删除失败，请稍后再试'.tr,
          err: !ok);
    }
  }

  /// 跳到来源聊天：群聊收藏按群聊构造（chatType 2 + groupId），
  /// c2c 收藏用对端 userId；均带 jumpToMsgId 供聊天页定位高亮
  void _goToSourceChat(dynamic message) {
    final me = Get.find<AppData>().user.value.id;
    final groupId = groupIdFromChatId(message.chatId?.toString() ?? '');
    info('[Fav] 🎯 跳到来源聊天: msgId=${message.msgId}, chatId=${message.chatId}, '
        'groupId=$groupId, jumpToMsgId=${message.msgId?.toString()}');
    if (groupId != null) {
      Get.toNamed(
        RouterName.chat,
        // 跳转契约必须传 Conversation 对象：ChatLogic.onInit 强转
        // Get.arguments as Conversation，传 Map 必崩（review P0 实锤）
        arguments: Conversation(
          // review P2-1：群跳转标题用群名（sourceNames 已解析），不是发送者昵称
          name: controller.sourceNames[groupId]?.isNotEmpty == true
              ? controller.sourceNames[groupId]!
              : (message.fromNickname ?? groupId),
          headImage: message.fromAvatar ?? '',
          lastMessage: '',
          timestamp: '',
          userId: me,
          unreadCount: 0,
          chatType: 2,
          groupId: groupId,
          groupName: controller.sourceNames[groupId]?.isNotEmpty == true
              ? controller.sourceNames[groupId]!
              : (message.fromNickname ?? groupId),
        )
          ..jumpToMsgId = message.msgId?.toString()
          ..jumpToMessageRecord = message is ChatMessage ? message : null,
      );
      return;
    }
    final peer = message.fromUserId == me ? message.toUserId : message.fromUserId;
    if (peer.toString().isEmpty) {
      OkToast.showToast('找不到来源会话'.tr, err: true);
      return;
    }
    Get.toNamed(
      RouterName.chat,
      arguments: Conversation(
        name: message.fromNickname ?? peer,
        headImage: message.fromAvatar ?? '',
        lastMessage: '',
        timestamp: '',
        userId: me,
        unreadCount: 0,
        chatType: 1,
        targetUserId: peer,
        targetUserName: message.fromNickname ?? peer,
        targetUserAvatar: message.fromAvatar ?? '',
      )
        ..jumpToMsgId = message.msgId?.toString()
        ..jumpToMessageRecord = message is ChatMessage ? message : null,
    );
  }
}

/// 收藏行（照稿 .fav-row：36px 类型彩色图标 + 内容/来源两行 + 0.5px 分隔）
class _FavRow extends StatelessWidget {
  const _FavRow({
    required this.message,
    required this.controller,
    required this.onTap,
  });

  final dynamic message;
  final FavoriteListController controller;
  final VoidCallback onTap;

  static (IconData, Color) _typeMeta(int? type) {
    // 类型码对齐 MessageType 枚举：1 文本/2 语音/3 位置/4 图片/5 视频/6 文件
    switch (type) {
      case 1:
        return (Icons.chat_bubble_outline, OkColors.primary); // 文字：绿
      case 2:
        return (Icons.mic_none_outlined, OkColors.purple); // 语音：紫
      case 3:
        return (Icons.location_on_outlined, OkColors.blue); // 位置：蓝
      case 4:
        return (Icons.image_outlined, OkColors.teal); // 图片：teal
      case 5:
        return (Icons.videocam_outlined, OkColors.pink); // 视频：粉
      case 6:
        return (Icons.insert_drive_file_outlined, OkColors.warning); // 文件：橙
      default:
        return (Icons.insert_drive_file_outlined, OkColors.blue); // 其他：蓝
    }
  }

  static String _displayContent(dynamic message) =>
      favoriteDisplayText(message.type as int?, message.content?.toString() ?? '');

  @override
  Widget build(BuildContext context) {
    final (icon, color) = _typeMeta(message.type);
    final time = _formatTime(message.timestamp as DateTime);
    return Material(
      color: OkColors.surface,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
              horizontal: OkSpacing.s16, vertical: 14),
          decoration: const BoxDecoration(
            border:
                Border(bottom: BorderSide(color: OkColors.divider, width: 0.5)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: color.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(OkRadius.r8),
                ),
                child: Icon(icon, size: 18, color: color),
              ),
              const SizedBox(width: OkSpacing.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _displayContent(message),
                      style: OkTextStyles.body.copyWith(fontSize: 15),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          // 来源名响应式：sourceNames 是 _resolveSourceNames 异步
                          // 补齐的 RxMap，ListView.builder 的 itemBuilder 在布局期
                          // 惰性执行，读不到外层 Obx 的依赖注册（收藏「来自未知用户」
                          // 根因）——必须在行内用自己的 Obx 订阅。
                          child: Obx(
                            () => Text(
                              '来自 @name'.trParams(
                                  {'name': controller.displayNameOf(message)}),
                              style: OkTextStyles.caption
                                  .copyWith(color: OkColors.textTertiary),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        Text(time,
                            style: OkTextStyles.caption
                                .copyWith(color: OkColors.textTertiary)),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _formatTime(DateTime time) {
    final now = DateTime.now();
    final diff = now.difference(time);
    if (diff.inDays == 0) {
      return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    } else if (diff.inDays == 1) {
      return '昨天'.tr;
    } else if (diff.inDays < 7) {
      // 周几展示文案（随语言翻译）
      final weekdays = ['周一'.tr, '周二'.tr, '周三'.tr, '周四'.tr, '周五'.tr, '周六'.tr, '周日'.tr];
      return weekdays[time.weekday - 1];
    }
    return '${time.month}/${time.day}';
  }
}
