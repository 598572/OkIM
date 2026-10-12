import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/message_content_summary.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 聊天页内搜索覆盖层。
///
/// fix-client-ui-quality P0：根治点击搜索结果触发 `_owner != null` 红屏。
/// 根因与 [ChatMessageListBody] 同源——原实现内层 Obx 包 ListView.builder，
/// itemBuilder 内读 Rx（searchResults / appData.user），Obx 的依赖注册表
/// 与 ListView 的 lazy Element 生命周期错位；叠加点击结果时同步 dispose
/// TextEditingController + jumpToMessage 同帧触发多个 Rx 写入 + 滚动动画，
/// 同一帧引爆 `_owner != null`。
///
/// 方案同 ChatMessageListBody：StatefulWidget + GetX `ever()` Worker（与
/// Element 1:1，initState 注册、dispose 解），Rx 变化 → setState → build
/// 只读 plain 变量，不读 Rx。TextEditingController 作 State 成员，统一释放。
class SearchOverlay extends StatefulWidget {
  final ChatLogic controller;

  const SearchOverlay({super.key, required this.controller});

  @override
  State<SearchOverlay> createState() => _SearchOverlayState();
}

class _SearchOverlayState extends State<SearchOverlay> {
  late final ChatLogic _controller;
  late final TextEditingController _searchController;
  final FocusNode _searchFocus = FocusNode();

  // plain 变量：build 仅读这些（不读 Rx），避免 lazy element 注册到 Obx scope。
  List<ChatMessage> _results = const [];
  String _myUserId = '';
  bool _isSearching = false;
  String _searchError = '';

  final List<Worker> _workers = [];

  @override
  void initState() {
    super.initState();
    _controller = widget.controller;
    _searchController = TextEditingController();
    _syncFromController(setStateIfNeeded: false);
    // 走查 8 轮：overlay 由 Obx 切换插入时 autofocus 不可靠，postFrame 主动聚焦
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });

    _workers.add(
      ever<List<ChatMessage>>(
        _controller.searchResults,
        (_) => _syncFromController(),
      ),
    );
    _workers.add(
      ever<dynamic>(_controller.appData.user, (_) => _syncFromController()),
    );
    _workers.add(
      ever<bool>(_controller.isSearching, (_) => _syncFromController()),
    );
    _workers.add(
      ever<String>(_controller.searchError, (_) => _syncFromController()),
    );
  }

  @override
  void dispose() {
    for (final w in _workers) {
      w.dispose();
    }
    _workers.clear();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _syncFromController({bool setStateIfNeeded = true}) {
    if (!mounted && setStateIfNeeded) return;
    final results = List<ChatMessage>.from(_controller.searchResults);
    final myUserId = _controller.appData.user.value.id;
    final isSearching = _controller.isSearching.value;
    final searchError = _controller.searchError.value;

    if (!setStateIfNeeded) {
      _results = results;
      _myUserId = myUserId;
      _isSearching = isSearching;
      _searchError = searchError;
      return;
    }

    setState(() {
      _results = results;
      _myUserId = myUserId;
      _isSearching = isSearching;
      _searchError = searchError;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: OkColors.surface,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    focusNode: _searchFocus,
                    decoration: InputDecoration(
                      hintText: '搜索聊天记录'.tr,
                      hintStyle: OkTextStyles.caption.copyWith(
                        color: OkColors.textTertiary,
                      ),
                      prefixIcon: Icon(
                        Icons.search,
                        size: 20,
                        color: OkColors.textTertiary,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(OkRadius.pill),
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(OkRadius.pill),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(OkRadius.pill),
                        borderSide: const BorderSide(
                          color: OkColors.primary,
                          width: 1.5,
                        ),
                      ),
                      filled: true,
                      fillColor: OkColors.bgPage,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      isDense: true,
                    ),
                    style: OkTextStyles.body.copyWith(fontSize: 14),
                    onChanged: (value) {
                      // 关键词空/非空态切换立即重建（_searchController.text 不触发
                      // StatefulWidget 重建，需手动 setState）
                      setState(() {});
                      _controller.searchMessages(value);
                    },
                  ),
                ),
                // 取消：直接 toggleSearch 关闭搜索（isSearchMode=false → 外层 Obx
                // 卸载本组件 → dispose 自动释放 _searchController，不再手动 dispose）。
                TextButton(
                  onPressed: () => _controller.toggleSearch(),
                  child: Text('取消'.tr, style: const TextStyle(fontSize: 14)),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            // 不再用 Obx 包 ListView：build 读 plain 变量，根治 _owner!=null。
            // CH7W-020：搜索三态——关键词为空/搜索中/无结果（+失败错误态）
            child: _buildBody(),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_searchController.text.trim().isEmpty) {
      return Center(
        child: Text(
          '输入关键词搜索聊天记录'.tr,
          style: const TextStyle(color: OkColors.textTertiary),
        ),
      );
    }
    if (_isSearching) {
      return const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (_searchError.isNotEmpty) {
      return Center(
        child: Text(
          '搜索失败，请重试'.tr,
          style: const TextStyle(color: OkColors.textTertiary),
        ),
      );
    }
    if (_results.isEmpty) {
      return Center(
        child: Text(
          '未找到相关消息'.tr,
          style: const TextStyle(color: OkColors.textTertiary),
        ),
      );
    }
    return ListView.builder(
      itemCount: _results.length,
      itemBuilder: (context, index) {
        final msg = _results[index];
        final isMe = msg.fromUserId == _myUserId;
        final typeIcon = _typeIcon(msg);
        return ListTile(
          dense: true,
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(OkRadius.r8),
            // CH7W-042：硬编码 purple[100] → 品牌语义色（我的消息=主色浅底）
            // CH7W-053/062：这里当时漏掉了仍是圆形 CircleAvatar，改为全端
            // 统一的方形圆角（尺寸/底色/图标语义均不变）
            child: Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              color: isMe ? OkColors.primarySoft : OkColors.bgNav,
              child: Icon(
                isMe ? Icons.person : Icons.person_outline,
                size: 16,
                color: OkColors.textInverse,
              ),
            ),
          ),
          title: Row(
            children: [
              // CH7W-005：非文本消息加类型小图标
              if (typeIcon != null) ...[
                Icon(typeIcon, size: 14, color: OkColors.textTertiary),
                const SizedBox(width: 4),
              ],
              Expanded(
                child: Text(
                  // CH7W-005：按消息真实形态出摘要，不泄漏原始 JSON
                  messageContentSummary(msg.content, msg.type),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14),
                ),
              ),
            ],
          ),
          subtitle: Text(
            _formatTime(msg.timestamp),
            style: const TextStyle(fontSize: 11, color: OkColors.textTertiary),
          ),
          // 不再同步 dispose controller：本组件随搜索关闭整体卸载，
          // jumpToMessage 的滚动也已拆帧（见 chat_logic），消除竞态。
          onTap: () => _controller.jumpToMessage(msg.msgId),
        );
      },
    );
  }

  /// 非文本消息的类型小图标（文本无图标）
  IconData? _typeIcon(ChatMessage msg) {
    switch (MessageType.fromCode(msg.type)) {
      case MessageType.image:
        return Icons.image_outlined;
      case MessageType.video:
        return Icons.videocam_outlined;
      case MessageType.voice:
        return Icons.mic_none;
      case MessageType.file:
        return Icons.insert_drive_file_outlined;
      case MessageType.location:
        return Icons.location_on_outlined;
      case MessageType.link:
        return Icons.link;
      case MessageType.mergeForward:
        return Icons.forum_outlined;
      default:
        return null;
    }
  }

  String _formatTime(DateTime dt) {
    return '${dt.month}/${dt.day} '
        '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}';
  }
}
