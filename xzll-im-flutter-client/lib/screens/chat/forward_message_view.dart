import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/api/user_api.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/forward_pagination.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_flutter_client/constant/app_event.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/message_content_summary.dart';
import 'package:xzll_im_flutter_client/services/conversation_service.dart';
import 'package:xzll_im_flutter_client/services/user_info_service.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// 转发消息底部弹窗 - 显示会话列表供用户选择转发目标
///
/// 使用方式：
/// ```dart
/// ForwardMessageView.show(context, message: chatMessage);
/// ```
class ForwardMessageView {
  ForwardMessageView._();

  /// 弹出转发选择器底部弹窗
  static Future<void> show(
    BuildContext context, {
    ChatMessage? message,
    List<ChatMessage>? messages,
  }) async {
    final targetMessages = messages ?? [if (message != null) message];
    if (targetMessages.isEmpty) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ForwardMessageBottomSheet(messages: targetMessages),
    );
  }
}

class _ForwardMessageBottomSheet extends StatefulWidget {
  final List<ChatMessage> messages;

  const _ForwardMessageBottomSheet({required this.messages});

  @override
  State<_ForwardMessageBottomSheet> createState() =>
      _ForwardMessageBottomSheetState();
}

class _ForwardMessageBottomSheetState
    extends State<_ForwardMessageBottomSheet> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  /// 所有会话（从ConversationService获取的Conversation列表）
  List<Conversation> _allConversations = [];
  List<Conversation> _filteredConversations = [];
  bool _isLoading = true;

  /// PP-079：主/备两条加载路径都失败 → 失败态（原实现失败静默成「暂无会话记录」）
  bool _loadFailed = false;
  String _searchKeyword = '';
  final Map<String, UserInfo> _senderInfos = {};

  @override
  void initState() {
    super.initState();
    _loadConversations();
    _loadSenderInfos();
  }

  /// 加载待转发消息的发送者信息（预览卡片头像/昵称）
  Future<void> _loadSenderInfos() async {
    final ids = widget.messages
        .map((m) => m.fromUserId)
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();
    if (ids.isEmpty) return;
    final infos = await UserInfoService.batchGetUserInfo(ids);
    if (!mounted) return;
    for (final e in infos.entries) {
      debug(
        '🔍 转发预览发送者头像: userId=${e.key}, '
        'headImage=${e.value.headImage}, '
        'resolve=${ApiConstants.resolveMediaUrl(e.value.headImage)}',
      );
    }
    setState(() {
      _senderInfos.addAll(infos);
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  /// CH7W-002：分页拉全量（满页续拉，缺页即停），转发目标不再受首屏 100 条限制。
  Future<List<Conversation>> _fetchAllConversationsForForward() async {
    final service = ConversationService();
    final all = <Conversation>[];
    const size = 100;
    for (int page = 1; page <= 20; page++) {
      // 防御上限：最多 2000 条
      final r = await service.getConversationList(
        currentPage: page,
        pageSize: size,
      );
      if (!r.success || r.data == null || r.data!.isEmpty) break;
      accumulateForwardPage<Conversation>(
        accumulated: all,
        pageItems: r.data!,
        keyOf: (c) => c.chatId ?? '',
        append: all.addAll,
      );
      if (!forwardListHasNextPage(r.data!, size)) break;
    }
    return all;
  }

  /// 加载会话列表
  Future<void> _loadConversations() async {
    try {
      final allConversations = await _fetchAllConversationsForForward();

      if (allConversations.isNotEmpty) {
        final enriched = await UserInfoService.enrichConversationsWithUserInfo(
          allConversations,
        );
        setState(() {
          _allConversations = enriched;
          _filteredConversations = List.from(_allConversations);
          _isLoading = false;
        });
        for (final c in _allConversations.take(20)) {
          debug(
            '转发选择器会话项 - chatId=${c.chatId}, name=${c.name}, '
            'targetUserId=${c.targetUserId}, targetUserName=${c.targetUserName}, '
            'targetUserAvatar=${c.targetUserAvatar}, groupAvatar=${c.groupAvatar}',
          );
        }
      } else {
        // 尝试使用UserApi.getChatList作为备选（同样分页拉全量，CH7W-002）
        try {
          final chatItems = <dynamic>[];
          for (int page = 1; page <= 20; page++) {
            final items = await UserApi.getChatList(
              currentPage: page,
              pageSize: 100,
            );
            chatItems.addAll(items);
            if (!forwardListHasNextPage(items, 100)) break;
          }
          setState(() {
            _allConversations = chatItems
                .map((item) => _chatItemToConversation(item))
                .toList();
            _filteredConversations = List.from(_allConversations);
            _isLoading = false;
          });
        } catch (e2) {
          debug('加载会话列表备选方案也失败: $e2');
          setState(() {
            _isLoading = false;
            _loadFailed = true; // PP-079
          });
        }
      }
    } catch (e, s) {
      debug('加载会话列表失败: $e');
      // 尝试备选方案（同样分页拉全量，CH7W-002）
      try {
        final chatItems = <dynamic>[];
        for (int page = 1; page <= 20; page++) {
          final items = await UserApi.getChatList(
            currentPage: page,
            pageSize: 100,
          );
          chatItems.addAll(items);
          if (!forwardListHasNextPage(items, 100)) break;
        }
        setState(() {
          _allConversations = chatItems
              .map((item) => _chatItemToConversation(item))
              .toList();
          _filteredConversations = List.from(_allConversations);
          _isLoading = false;
        });
      } catch (e2) {
        debug('加载会话列表备选方案也失败: $e2');
        setState(() {
          _isLoading = false;
          _loadFailed = true; // PP-079
        });
      }
    }
  }

  /// 将ChatItem转换为Conversation
  Conversation _chatItemToConversation(ChatItem item) {
    return Conversation(
      name:
          item.otherUserName ??
          item.otherUserFullName ??
          item.otherUserId ??
          '未知'.tr,
      headImage: item.otherUserAvatar ?? '',
      lastMessage: item.lastMessageContent,
      timestamp: '',
      userId: '',
      unreadCount: item.unreadCount,
      chatId: item.chatId,
      targetUserId: item.otherUserId,
      targetUserName: item.otherUserName ?? item.otherUserFullName,
      targetUserAvatar: item.otherUserAvatar,
      lastMsgTime: item.lastMsgTime,
    );
  }

  /// 过滤会话列表
  void _filter(String keyword) {
    setState(() {
      _searchKeyword = keyword.trim().toLowerCase();
      if (_searchKeyword.isEmpty) {
        _filteredConversations = List.from(_allConversations);
      } else {
        _filteredConversations = _allConversations.where((conv) {
          final name = conv.name.toLowerCase();
          final targetName = (conv.targetUserName ?? '').toLowerCase();
          final groupName = (conv.groupName ?? '').toLowerCase();
          return name.contains(_searchKeyword) ||
              targetName.contains(_searchKeyword) ||
              groupName.contains(_searchKeyword);
        }).toList();
      }
    });
  }

  /// 获取消息预览文本
  String _getMessagePreview() {
    final first = widget.messages.first;
    final msgType = MessageType.fromCode(first.type);
    if (widget.messages.length > 1) {
      return '[@n条消息]'.trParams({'n': '${widget.messages.length}'});
    }
    switch (msgType) {
      case MessageType.text:
        final content = first.content;
        return content.length > 60 ? '${content.substring(0, 60)}...' : content;
      case MessageType.image:
        return '[图片]'.tr;
      case MessageType.voice:
        return '[语音消息]'.tr;
      case MessageType.video:
        return '[视频]'.tr;
      case MessageType.file:
        return '[文件]'.tr;
      case MessageType.location:
        return '[位置]'.tr;
      case MessageType.emoji:
        return '[表情]'.tr;
      case MessageType.link:
        return '[链接]'.tr;
      case MessageType.mergeForward:
        return '[聊天记录]'.tr;
      default:
        // 未知/非文本格式一律不暴露原始 JSON（图片/语音等 content 是结构化 JSON）
        return '[非文本消息]'.tr;
    }
  }

  /// 点击会话 - 弹出确认对话框
  void _onConversationTap(Conversation conversation) {
    final targetName =
        conversation.groupName ??
        conversation.targetUserName ??
        conversation.name;
    final displayAvatar =
        conversation.groupAvatar ??
        conversation.targetUserAvatar ??
        conversation.headImage;

    Get.dialog(
      AlertDialog(
        title: Text('确认转发'.tr),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('将消息转发给'.tr),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.grey[100],
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  // CH7W-065：确认弹窗头像影子收编 OkAvatar，尺寸 32→归档 m
                  OkAvatar(
                    name: targetName,
                    imageUrl:
                        (displayAvatar.isNotEmpty &&
                            displayAvatar.startsWith('http'))
                        ? displayAvatar
                        : null,
                    size: OkAvatarSize.m,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      targetName,
                      style: const TextStyle(fontWeight: FontWeight.w500),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Get.back(), child: Text('取消'.tr)),
          ElevatedButton(
            onPressed: () {
              Get.back(); // 关闭确认对话框
              _doForward(conversation);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: OkColors.primary,
              foregroundColor: Colors.white,
            ),
            child: Text('转发'.tr),
          ),
        ],
      ),
    );
  }

  /// 执行转发
  Future<void> _doForward(Conversation targetConversation) async {
    final chatId = targetConversation.chatId;
    if (chatId == null || chatId.isEmpty) {
      Get.snackbar('错误'.tr, '无法获取目标会话ID'.tr, snackPosition: SnackPosition.TOP);
      return;
    }

    final chatType = targetConversation.chatType ?? 1;

    try {
      // 优先使用后端转发API（逐条转发，服务端处理）
      // 多条消息时循环逐条转发，统计成功数
      var successCount = 0;
      for (final m in widget.messages) {
        final ok = await UserApi.forwardMessage(
          msgId: int.tryParse(m.msgId),
          targetChatId: chatId,
          chatType: chatType,
        );
        if (ok) successCount++;
      }

      if (successCount > 0) {
        Navigator.pop(context); // 关闭底部弹窗
        // 走查 8 轮：转发全在服务端处理，本端不发消息 → 会话列表不更新，
        // 必须 refresh 才看到。成功后手动 fire 会话事件（更新 lastMessage；
        // 不在列表则新增，头像/昵称沿用转发列表已 enrich 的数据）
        AppEvent.onConversationUpdated.add(
          targetConversation.copyWith(
            lastMessage: widget.messages.length > 1
                ? '[聊天记录]'.tr
                : messageContentSummary(
                    widget.messages.first.content,
                    widget.messages.first.type,
                    fallback: '[消息]'.tr,
                  ),
            lastMsgTime: DateTime.now().millisecondsSinceEpoch,
            timestamp: DateTime.now().toString().substring(11, 16),
            unreadCount: 0,
          ),
        );
        Get.snackbar(
          '转发成功'.tr,
          '已转发 @ok/@total 条消息给 @name'.trParams({
            'ok': '$successCount',
            'total': '${widget.messages.length}',
            'name':
                '${targetConversation.groupName ?? targetConversation.targetUserName ?? targetConversation.name}',
          }),
          snackPosition: SnackPosition.TOP,
          duration: const Duration(seconds: 2),
          backgroundColor: Colors.green[50],
          colorText: Colors.green[800],
        );
      } else {
        Get.snackbar(
          '转发失败'.tr,
          '服务器处理失败，请重试'.tr,
          snackPosition: SnackPosition.TOP,
          backgroundColor: Colors.red[50],
          colorText: Colors.red[800],
        );
      }
    } catch (e, s) {
      debug('转发异常: $e');
      Get.snackbar(
        '转发失败'.tr,
        '发生异常: @e'.trParams({'e': '$e'}),
        snackPosition: SnackPosition.TOP,
        backgroundColor: Colors.red[50],
        colorText: Colors.red[800],
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final maxHeight = screenHeight * 0.75;

    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: const BoxDecoration(
        color: OkColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 顶部拖拽条
          Container(
            margin: const EdgeInsets.only(top: 8),
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: OkColors.dividerStrong,
              borderRadius: BorderRadius.circular(2),
            ),
          ),

          // 标题栏
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Text(
                  '转发给...'.tr,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Spacer(),
                GestureDetector(
                  onTap: () => Navigator.pop(context),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: OkColors.bgNav,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      '取消'.tr,
                      style: const TextStyle(
                        fontSize: 14,
                        color: OkColors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 消息预览卡片
          // CH7W-022：底色 grey[50] 近白不可见 → 加深 grey[200]（对齐
          // message_bubble 合并转发气泡，带描边一眼可辨）
          // 注：CH7W-042 令牌化曾换 bgPage/divider（#F7F7F7/#E5E5E5 近白），
          // 丢失加深语义——回退 grey[200]+shade300 与 message_bubble 气泡一致
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.grey[200],
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.grey.shade300),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.messages.isNotEmpty) ...[
                  // CH7W-065：预览卡片头像影子收编 OkAvatar，尺寸 32→归档 m；
                  // resolveMediaUrl 归一化保留，加载失败由组件 errorWidget 兜底
                  Builder(
                    builder: (_) {
                      final info =
                          _senderInfos[widget.messages.first.fromUserId];
                      final url = ApiConstants.resolveMediaUrl(info?.headImage);
                      final name =
                          info?.userFullName ??
                          info?.userName ??
                          widget.messages.first.fromUserId;
                      return OkAvatar(
                        name: name,
                        imageUrl: url.isNotEmpty ? url : null,
                        size: OkAvatarSize.m,
                      );
                    },
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.messages.length == 1 &&
                          _senderInfos[widget.messages.first.fromUserId]
                                  ?.userFullName !=
                              null)
                        Text(
                          _senderInfos[widget.messages.first.fromUserId]!
                                  .userFullName ??
                              '',
                          style: const TextStyle(
                            fontSize: 12,
                            color: OkColors.primary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      Text(
                        _getMessagePreview(),
                        style: const TextStyle(
                          fontSize: 14,
                          color: Colors.black87,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 8),

          // 搜索框
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: OkColors.bgPage,
              borderRadius: BorderRadius.circular(10),
            ),
            child: TextField(
              controller: _searchController,
              focusNode: _searchFocusNode,
              decoration: InputDecoration(
                hintText: '搜索联系人或群聊'.tr,
                hintStyle: TextStyle(
                  color: OkColors.textTertiary,
                  fontSize: 14,
                ),
                border: InputBorder.none,
                icon: Icon(
                  Icons.search,
                  size: 20,
                  color: OkColors.textTertiary,
                ),
                suffixIcon: _searchKeyword.isNotEmpty
                    ? IconButton(
                        icon: Icon(
                          Icons.clear,
                          size: 18,
                          color: OkColors.textTertiary,
                        ),
                        onPressed: () {
                          _searchController.clear();
                          _filter('');
                        },
                      )
                    : null,
              ),
              style: const TextStyle(fontSize: 14),
              onChanged: _filter,
            ),
          ),

          const SizedBox(height: 8),

          // 会话列表
          Expanded(child: _buildConversationList()),
        ],
      ),
    );
  }

  /// 构建会话列表
  Widget _buildConversationList() {
    if (_isLoading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(20.0),
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }

    if (_filteredConversations.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.chat_bubble_outline,
                size: 40,
                color: OkColors.dividerStrong,
              ),
              const SizedBox(height: 8),
              Text(
                // PP-079：加载失败不伪装成「暂无会话记录」
                _loadFailed
                    ? '会话列表加载失败，下拉或重试'.tr
                    : (_searchKeyword.isNotEmpty
                          ? '未找到匹配的会话'.tr
                          : '暂无会话记录'.tr),
                style: TextStyle(
                  color: _loadFailed ? OkColors.danger : OkColors.textTertiary,
                  fontSize: 14,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      itemCount: _filteredConversations.length,
      separatorBuilder: (_, __) => const Divider(height: 1, indent: 72),
      itemBuilder: (context, index) {
        final conv = _filteredConversations[index];
        return _buildConversationItem(conv);
      },
    );
  }

  /// 构建单个会话项
  Widget _buildConversationItem(Conversation conversation) {
    final displayName =
        conversation.groupName ??
        conversation.targetUserName ??
        conversation.name;
    final displayAvatar =
        conversation.groupAvatar ??
        conversation.targetUserAvatar ??
        conversation.headImage;
    // 按消息类型格式化摘要，避免图片等 JSON 内容（{"url":...}）原样显示
    final lastMsg = _formatConversationLastMessage(conversation);

    return InkWell(
      onTap: () => _onConversationTap(conversation),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        child: Row(
          children: [
            // 头像（CH7W-065：影子收编 OkAvatar，尺寸归档 xl(48)；
            // 原 isGroup 蓝底/单聊绿底改按名稳定取色彩底，
            // 网络图加载失败由组件 errorWidget 兜底首字母）
            OkAvatar(
              name: displayName,
              imageUrl:
                  (displayAvatar.isNotEmpty && displayAvatar.startsWith('http'))
                  ? displayAvatar
                  : null,
              size: OkAvatarSize.xl,
            ),
            const SizedBox(width: 12),

            // 名称和最后一条消息
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayName.isNotEmpty ? displayName : '未知会话'.tr,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (lastMsg.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      lastMsg.length > 25
                          ? '${lastMsg.substring(0, 25)}...'
                          : lastMsg,
                      style: TextStyle(
                        fontSize: 13,
                        color: OkColors.textSecondary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),

            // 箭头图标
            Icon(Icons.chevron_right, color: OkColors.textTertiary, size: 20),
          ],
        ),
      ),
    );
  }

  /// 会话最后一条消息的展示摘要（图片/语音等 JSON content 不原样显示）
  String _formatConversationLastMessage(Conversation conversation) {
    final raw = conversation.lastMessage ?? '';
    if (raw.isEmpty) return '';
    switch (MessageType.fromCode(conversation.lastMsgFormat ?? 0)) {
      case MessageType.image:
        return '[图片]'.tr;
      case MessageType.voice:
        return '[语音消息]'.tr;
      case MessageType.video:
        return '[视频]'.tr;
      case MessageType.file:
        return '[文件]'.tr;
      case MessageType.location:
        return '[位置]'.tr;
      case MessageType.emoji:
        return '[表情]'.tr;
      case MessageType.link:
        return '[链接]'.tr;
      case MessageType.mergeForward:
        return '[聊天记录]'.tr;
      case MessageType.text:
      case MessageType.system:
      case MessageType.recall:
      case MessageType.unknown:
      default:
        return '[消息]'.tr;
    }
  }
}
