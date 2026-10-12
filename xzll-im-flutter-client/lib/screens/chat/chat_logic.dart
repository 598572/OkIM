import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'dart:convert';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:xzll_im_flutter_client/api/user_api.dart';
import 'package:xzll_im_flutter_client/config/api_config.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/app_event.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/models/domain/message_status_changed_model.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/character_utils.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/jump_position.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/message_content_summary.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/pending_message_locator.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/retry_message_merge.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/message_merger.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/realtime_read_policy.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/message_time_formatter.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:xzll_im_flutter_client/screens/chat/utils/reverse_scroll_offset.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/scroll_target_refiner.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/sender_display_name.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/withdraw_policy.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/reaction_store.dart';
import 'package:xzll_im_flutter_client/screens/mine/stickers/sticker_scope.dart';
import 'package:xzll_im_flutter_client/screens/chat/message_read_detail_page.dart';
import 'package:xzll_im_flutter_client/screens/group/utils/group_permission_policy.dart';
import 'package:xzll_im_flutter_client/screens/chat/widgets/group_call_member_sheet.dart';
import 'package:xzll_im_flutter_client/utils/group_call_policy.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_logic.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/services/chat_history_service.dart';
import 'package:xzll_im_flutter_client/services/media_preprocess_service.dart';
import 'package:xzll_im_flutter_client/services/user_info_service.dart';
import 'package:xzll_im_flutter_client/services/friend_service.dart';
import 'package:xzll_im_flutter_client/models/request/friend_list_request.dart';
import 'package:xzll_im_flutter_client/screens/contacts/contacts_logic.dart';
import 'package:xzll_im_flutter_client/services/call_service.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_service.dart';
import 'package:xzll_im_flutter_client/screens/group/group_join_requests/group_join_requests_logic.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:xzll_im_flutter_client/utils/uuid_generator.dart' as app_uuid;
import 'package:xzll_im_flutter_client/utils/server_msg_status.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_sdk/xzll_im_sdk.dart';

/// 打磨核验钩子：把「发送在途」窗口拉长到指定毫秒，用于稳定复现
/// 「发送在途时的新输入是否被丢弃」（PP-081）与「异常后是否停在发送中」（PP-083）。
///
/// 用法：`flutter build apk --debug --dart-define=POLISH_SEND_DELAY_MS=8000`
/// 默认 0 —— 常量折叠后 `kPolishSendDelayMs > 0` 恒假，该分支被编译期裁剪，
/// **release 构建不受任何影响**。
const int kPolishSendDelayMs = int.fromEnvironment(
  'POLISH_SEND_DELAY_MS',
  defaultValue: 0,
);

class ChatLogic extends GetxController implements GroupInfoBadgeRefresher {
  /// 当前会话
  late Conversation conversation;

  /// IM SDK管理器
  final IMSDKManager _imSdkManager;
  final AppData _appData;
  final PlazaService _plazaService;

  /// 测试可注入 IMSDKManager/AppData（默认走 GetX）；生产调用无需传参。
  ChatLogic({
    IMSDKManager? imSdkManager,
    AppData? appData,
    PlazaService? plazaService,
  }) : _imSdkManager = imSdkManager ?? Get.find<IMSDKManager>(),
       _appData = appData ?? Get.find<AppData>(),
       _plazaService = plazaService ?? PlazaService() {
    // 构造期注册滚动位置监听（不依赖 onInit，测试与生产一致）：
    // 用户上滑后增量合并/已读刷新不再强制跳底。
    _setupScrollPositionListener();
  }

  /// 历史消息服务
  final ChatHistoryService _historyService = ChatHistoryService();

  /// ✅ 会话管理器（自动处理会话状态）
  ChatSessionManager? _sessionManager;

  /// 暴露appData供视图使用
  AppData get appData => _appData;

  /// 文本输入控制器
  final TextEditingController textController = TextEditingController();

  /// 滚动控制器
  final ScrollController scrollController = ScrollController();

  /// 响应式消息列表
  final RxList<ChatMessage> messages = <ChatMessage>[].obs;

  /// 发送中状态
  final RxBool isSending = false.obs;

  /// 对方用户信息（用于显示头像和昵称）
  final Rx<UserInfo?> targetUserInfo = Rx<UserInfo?>(null);

  /// 事件流订阅
  StreamSubscription? _messageStatusSubscription;
  StreamSubscription? _newMessageSubscription;
  StreamSubscription? _mediaDownloadSubscription;

  /// 群撤回状态机（spec-002 治假成功）
  /// "撤回中"瞬态：用本地集合记录正在撤回的 msgId，仅用于阻断重复点击 +
  /// 终态(成功/失败/超时)回滚定位。不放 MessageStatus 枚举、不入 DB——
  /// 枚举建模的是消息生命周期持久态，撤回中是几秒级 UI 交互瞬态。
  final Set<String> _withdrawingGroupMsgIds = <String>{};

  /// A1 实时已读：群已读回执防抖刷新定时器（服务端权威 readCount，避免本地 +1 双计）
  Timer? _groupReadRefreshTimer;

  /// 用户是否已上滑离开底部：初始加载/服务端合并时据此决定是否强制跳底，
  /// 避免增量更新把正在看历史的用户拽回底部（feat-group-read-count-refresh）。
  bool _userScrolledAway = false;

  /// 群撤回超时定时器（msgId → 5s 超时保护）
  final Map<String, Timer> _groupWithdrawTimers = <String, Timer>{};

  /// 群撤回结果订阅
  StreamSubscription? _groupWithdrawResultSubscription;

  /// 附件面板显示状态
  final RxBool showAttachmentPanel = false.obs;

  /// 表情面板显示状态
  final RxBool showEmojiPanel = false.obs;

  /// 语音模式（替换输入框为"按住说话"）
  final RxBool isVoiceMode = false.obs;

  /// @成员选择器显示状态
  final RxBool showMemberSelector = false.obs;

  /// 输入框是否有文字（用于切换+号/发送按钮）
  final RxBool hasInputText = false.obs;

  /// 被@的成员列表 { userId: nickname }
  final RxMap<String, String> atMembers = <String, String>{}.obs;

  /// 对方正在输入状态
  final RxBool isOtherTyping = false.obs;

  /// 引用回复的消息
  final Rx<ChatMessage?> replyingToMessage = Rx<ChatMessage?>(null);

  /// 收藏的消息ID集合
  final RxSet<String> favoriteMessageIds = <String>{}.obs;

  /// 消息表情回应（照稿 .reaction 角标）：仅本地闭环，key 走 [ReactionStore.key]
  final RxMap<String, String> messageReactions = <String, String>{}.obs;

  /// 群公告（照稿 .notice 群公告条）：进群异步拉取，空则不展示
  final RxString groupNotice = ''.obs;

  /// 聊天设置本地镜像（照稿 showSheet 聊天设置：置顶/免打扰开关态）
  final RxBool isChatPinned = false.obs;
  final RxBool isChatMuted = false.obs;

  /// 搜索模式
  final RxBool isSearchMode = false.obs;

  /// 搜索结果列表
  final RxList<ChatMessage> searchResults = <ChatMessage>[].obs;

  /// 消息列表锚点 key（msgId/mergeKey → GlobalKey），供搜索跳转精确居中定位
  final Map<String, GlobalKey> messageAnchorKeys = {};

  /// 搜索关键词
  final RxString searchKeyword = ''.obs;

  /// CH7W-020：搜索进行中 / 搜索失败文案（overlay 三态：关键词为空/搜索中/无结果+错误）
  final RxBool isSearching = false.obs;
  final RxString searchError = ''.obs;

  /// 高亮消息ID（搜索跳转后短暂高亮）
  final RxString highlightedMsgId = ''.obs;

  /// 搜索防抖Timer
  Timer? _searchDebounceTimer;
  Timer? _highlightClearTimer; // fix-client-ui-quality：高亮清除定时器，onClose 统一取消

  /// 跳转锚点保护行（根因4）：replace:true 重载（离线同步/通话返回）会把刚合并
  /// 的锚点消息整批冲掉——重载合并时把该副本重新并入，保证跳转定位不丢目标。
  ChatMessage? _jumpAnchorMessage;

  /// 锚点拉取是否网络失败（根因5）：区分「网络异常，定位失败」与
  /// 「原消息可能已删除」，原实现把网络失败误报成消息已删除。
  bool _anchorFetchFailed = false;

  /// 消息列表项估算高度（jumpToMessage 滚动估算用；精度待真机验证后决定是否升级）
  static const double _kEstimatedMessageItemHeight = 80.0;

  /// 跳转定位迭代逼近最大轮数（估算 → 实测拟合重估 → 再滚）
  static const int _kJumpMaxRounds = 4;

  /// 上拉加载更多 - 加载中状态
  final RxBool isLoadingMore = false.obs;

  /// 上拉加载更多 - 是否还有更多历史消息
  final RxBool hasMoreHistory = true.obs;

  /// 当前文件上传信息 (null表示无上传)
  /// Map: { 'progress': double, 'fileName': String, 'onCancel': VoidCallback? }
  final Rx<Map<String, dynamic>?> currentUpload = Rx<Map<String, dynamic>?>(
    null,
  );

  /// 文件上传取消标志
  bool _uploadCancelled = false;

  /// 输入状态节流Timer
  Timer? _typingNotifyTimer;

  /// 对方输入状态自动清除Timer（替代Future.delayed，避免竞态）
  Timer? _typingClearTimer;

  /// 输入状态变化的流订阅
  StreamSubscription? _typingStatusSubscription;

  /// 已读回执变化的流订阅
  StreamSubscription? _readReceiptSubscription;

  /// 离线消息同步完成的流订阅
  StreamSubscription? _offlineSyncSubscription;

  /// 键盘观察者
  _KeyboardObserver? _keyboardObserver;

  /// 是否为群聊
  bool get isGroupChat =>
      conversation.chatType == 2 || conversation.groupId != null;

  /// 是否可以发送消息（群聊已退出/已解散时为false）
  final RxBool canSendMessage = true.obs;

  /// 群状态是否已完成校验（进会话首帧不闪输入框/禁言提示：状态返回前渲染占位）
  final RxBool groupStatusReady = false.obs;

  /// 多选转发模式（长按消息 → 多选 → 逐条/合并转发）
  final RxBool isMultiSelectMode = false.obs;

  /// 多选模式下已选消息 ID（msgId 优先，未回填时用 clientMsgId）
  final RxSet<String> selectedMsgIds = <String>{}.obs;

  /// 当前选中的消息（按消息列表顺序）
  List<ChatMessage> get selectedMessages => messages
      .where(
        (m) =>
            selectedMsgIds.contains(m.msgId) ||
            (m.clientMsgId.isNotEmpty &&
                selectedMsgIds.contains(m.clientMsgId)),
      )
      .toList();

  /// 进入多选模式（清空上次选择）
  void enterMultiSelectMode() {
    selectedMsgIds.clear();
    isMultiSelectMode.value = true;
  }

  /// 退出多选模式
  void exitMultiSelectMode() {
    selectedMsgIds.clear();
    isMultiSelectMode.value = false;
  }

  /// 切换单条消息选中态
  void toggleMessageSelection(ChatMessage message) {
    // 合并转发消息（聊天记录）不支持再次转发：多选阶段直接不可选
    if (message.type == MessageType.mergeForward.code) {
      Get.snackbar('提示'.tr, '聊天记录暂不支持转发'.tr, duration: const Duration(seconds: 1));
      return;
    }
    final key = message.msgId.isNotEmpty ? message.msgId : message.clientMsgId;
    if (key.isEmpty) return;
    if (!selectedMsgIds.remove(key)) {
      selectedMsgIds.add(key);
    }
  }

  /// 群成员信息缓存 {userId: nickname}
  final RxMap<String, String> groupMemberNames = <String, String>{}.obs;

  /// 群成员头像缓存 {userId: headImageUrl}
  final RxMap<String, String> groupMemberAvatars = <String, String>{}.obs;

  /// 当前用户在该群是否为群主/管理员（_loadGroupMembers 回填；撤回他人权限用）
  final RxBool isGroupOwner = false.obs;
  final RxBool isGroupAdmin = false.obs;

  /// 群广场审核制：本群待审加入申请数（顶部横条数据源；
  /// 仅群主/管理员进群聊时拉取，见 _loadGroupMembers 角色回填后触发）
  final RxInt joinRequestCount = 0.obs;

  /// 本次会话内横条是否已被用户关闭（controller 内存态，退出聊天页即重置）
  final RxBool joinBannerDismissed = false.obs;

  /// feat-group-permissions：禁言态
  /// [isGroupMuted] 当前用户被单人禁言（_loadGroupMembers 回填当前用户 muteFlag）
  /// [allGroupMuted] 全员禁言开关（_checkGroupStatus 回填 groupInfo.allMuted）
  /// 两者共同决定输入框置灰与发送失败文案（见 disabledInputHint）。
  final RxBool isGroupMuted = false.obs;
  final RxBool allGroupMuted = false.obs;

  /// 输入框置灰 / 发送失败时的提示文案（feat-group-permissions）。
  /// 优先级：单人禁言 > 全员禁言 > 兜底（解散/退出）。逻辑抽到纯函数，便于单测。
  String get disabledInputHint => GroupPermissionPolicy.disabledInputHint(
    isMuted: isGroupMuted.value,
    allMuted: allGroupMuted.value,
    isOwner: isGroupOwner.value,
    isAdmin: isGroupAdmin.value,
  );

  @override
  void onInit() {
    super.onInit();
    // 从路由参数中获取会话对象
    conversation = Get.arguments as Conversation;

    // 照稿：聊天设置开关态以会话列表数据为初值（更多 sheet 展示/切换）
    isChatPinned.value = conversation.isPinned;
    isChatMuted.value = conversation.isMuted;
    // 照稿 .notice：群聊异步拉群公告（浅绿公告条数据源，失败静默不展示）
    if (isGroupChat) {
      _loadGroupNotice();
    }
    // ch7d 片4：注册「当前会话」发送范围（表情商店跨页发送 [stk:] 大表情）
    StickerScope.bind(_getChatId(), (content) async {
      await sendTextMessage(content);
      return true;
    });

    // ✅ 监听输入框文字变化，切换+号/发送按钮
    textController.addListener(() {
      hasInputText.value = textController.text.trim().isNotEmpty;
    });

    // ✅ 监听软键盘变化，自动滚动到底部
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _setupKeyboardListener();
    });
    // ✅ 设置当前打开的会话ID（用于上下文感知的ACK）
    final currentUserId = _appData.user.value.id;
    final chatId = _getChatId();
    if (currentUserId.isNotEmpty && chatId.isNotEmpty) {
      AppEvent.currentOpenChatId.add(chatId);
      info(
        "🔓 设置当前打开会话: $chatId, 群聊: $isGroupChat",
        tag: 'chat',
        fields: {'chatId': chatId, 'isGroup': isGroupChat},
      );

      // ✅ 使用SDK的会话管理器（自动处理会话状态）
      _sessionManager = _imSdkManager.openChatSession(chatId);

      // ✅ 清零该会话的未读数（延迟到下一个事件循环，避免在build期间修改状态）
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          final conversationLogic = Get.find<ConversationLogic>();
          conversationLogic.clearUnreadCount(chatId);

          // 同步清零SDK本地数据库的未读数（否则底部导航badge不会更新）
          await _imSdkManager.updateConversationUnreadCount(chatId, 0);
          // CH7W-069：真正读掉——清除 [有人@我] 标记（独立于未读清零，
          // 避免会话内自动已读把刚置位的标记秒清）
          await _imSdkManager.clearAtMeFlag(chatId);

          // 通知badge重新计算
          final cleared = conversationLogic.conversationList.firstWhere(
            (c) => c.chatId == chatId,
            orElse: () => Conversation(
              name: '',
              headImage: '',
              lastMessage: '',
              timestamp: '',
              userId: '',
              chatId: chatId,
              unreadCount: 0,
            ),
          );
          AppEvent.onConversationUpdated.add(cleared.copyWith(unreadCount: 0));
        } catch (e, s) {
          info("⚠️ 无法清零未读数: $e");
        }
      });
    }

    // WebSocket 由应用全局管理，聊天页不再负责连接
    _setupMessageListeners();

    // ✅ 成员/对方信息先于消息加载启动：头像昵称尽早填充，
    //    避免进群后消息先渲染灰色占位、信息返回后再闪一次。
    if (isGroupChat) {
      // ✅ 先加载群成员，再校验群状态（避免竞态：成员列表未加载完导致校验跳过）
      _loadGroupMembersAndCheckStatus();
    } else {
      // ✅ 获取对方用户信息（用于显示头像和昵称）
      _loadTargetUserInfo();
      // 单聊不需要群状态校验：直接放行输入框（否则 groupStatusReady 恒 false 导致输入框消失）
      groupStatusReady.value = true;
    }

    // ✅ 修复：顺序加载消息，避免并发竞态导致离线消息丢失
    initMessagesAndSync();

    // ✅ 监听对方输入状态
    _setupTypingStatusListener();

    // ✅ 监听已读回执
    _setupReadReceiptListener();

    // ✅ 监听离线消息同步完成，重载当前聊天消息
    _offlineSyncSubscription = AppEvent.onOfflineSyncComplete.stream.listen((
      chatId,
    ) {
      if (chatId == _getChatId()) {
        info('🔄 离线同步完成，重载聊天消息: $chatId');
        _loadHistoryMessages();
      }
    });

    // ✅ 监听媒体下载完成（缩略图下载后刷新对应消息气泡）
    _mediaDownloadSubscription = _imSdkManager.onMediaDownloadComplete.listen((
      entry,
    ) {
      final msgId = entry.key;
      final dlChatId = entry.value;
      if (dlChatId == chatId) {
        // 刷新该条消息的 content（从DB重新读取以拿到 localThumbnailPath）
        _refreshSingleMessage(msgId);
      }
    });

    // ✅ 已读回执移至 _initMessagesAndSync 末尾执行（需等消息加载完成）
  }

  /// 顺序加载历史消息 + 标记过期发送中消息为失败
  ///
  /// 修复：先加载本地DB，再同步服务端，最后标记 sending→fail。
  /// 之前 _loadHistoryMessages 和 _checkAndSyncMessages 并发执行，
  /// 导致服务端同步可能用 replace:true 覆盖掉本地的离线消息。
  /// 公开为测试入口（原私有 _initMessagesAndSync）：顺序加载历史消息 + 标记过期
  /// 发送中消息为失败 + 发送已读回执。生产代码由 onInit 调用。
  Future<void> initMessagesAndSync() async {
    info('[Chat] 🔄 initMessagesAndSync 开始');
    await _loadHistoryMessages();
    info('[Chat] 🔄 _loadHistoryMessages 完成, 当前消息数=${messages.length}');
    _markStaleSendingAsFailed();
    // 消息加载完成后发送已读回执（使用 READ_RECEIPT type=14 批量标记已读）；
    // 已读回执失败不能中断后续的收藏跳转定位（收藏跳转定位失效根因），单独兜底
    try {
      _sendReadReceiptOnEnter();
    } catch (e, s) {
      error('⚠️ 发送已读回执异常（不影响后续流程）: $e\n$s');
    }
    // 收藏跳转定位：历史消息就绪后跳到目标消息（居中+高亮3s）；
    // 立即清空防止再次进入重复跳
    final jumpId = conversation.jumpToMsgId;
    if (jumpId != null && jumpId.isNotEmpty) {
      info(
        '[Chat] 🎯 init 消费 jumpId=$jumpId, '
        'anchor=${conversation.jumpToMessageRecord != null}',
      );
      conversation.jumpToMsgId = null;
      final jumpRecord = conversation.jumpToMessageRecord;
      conversation.jumpToMessageRecord = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!isClosed) jumpToMessage(jumpId, anchorMessage: jumpRecord);
      });
    }
    info('[Chat] 🔄 initMessagesAndSync 完成');
  }

  /// 获取聊天ID
  String _getChatId() {
    if (conversation.chatId?.isNotEmpty == true) {
      return conversation.chatId!;
    }
    if (isGroupChat && conversation.groupId?.isNotEmpty == true) {
      return ChatIdUtils.generateGroupChatId(conversation.groupId!);
    }
    final currentUserId = _appData.user.value.id;
    final targetUserId = conversation.targetUserId ?? '';
    return ChatIdUtils.generateC2CChatId(currentUserId, targetUserId);
  }

  /// 会话 ID（含兜底推导）；第12章消息助手面板入口复用同一口径
  String get effectiveChatId => _getChatId();

  /// 加载群成员信息并校验群状态（顺序执行，避免竞态）
  Future<void> _loadGroupMembersAndCheckStatus() async {
    await _loadGroupMembers();
    await _checkGroupStatus();
  }

  /// 加载群成员信息
  Future<void> _loadGroupMembers() async {
    if (!isGroupChat || conversation.groupId == null) return;

    try {
      info('📥 加载群成员信息: ${conversation.groupId}');
      // 先展示本地缓存（头像/昵称），避免每次进群先灰色占位再刷新闪烁
      final cached = await _imSdkManager.getCachedGroupMembers(
        conversation.groupId!,
      );
      for (final member in cached) {
        final userId = member['userId']?.toString() ?? '';
        if (userId.isEmpty) continue;
        final nickname = member['nickname']?.toString();
        final headImage = member['headImage']?.toString();
        if (nickname != null && nickname.isNotEmpty) {
          groupMemberNames[userId] = nickname;
        }
        if (headImage != null && headImage.isNotEmpty) {
          groupMemberAvatars[userId] = headImage;
        }
      }
      if (cached.isNotEmpty) {
        groupMemberNames.refresh();
        // 已读 N/M 分母回填：缓存命中即用缓存成员数，
        // 避免首帧"1 已读"→成员加载后"1/4 已读"的布局跳动。
        if (conversation.memberCount == null || conversation.memberCount == 0) {
          conversation = conversation.copyWith(memberCount: cached.length);
        }
        info('📥 群成员缓存命中: ${cached.length} 人，后台刷新');
      }

      final members = await UserApi.getGroupMembers(
        groupId: conversation.groupId!,
      );
      await _imSdkManager.saveGroupMembers(conversation.groupId!, members);
      final currentUserId = _appData.user.value.id;
      for (final member in members) {
        final userId = member['userId']?.toString() ?? '';
        if (userId.isEmpty) continue;
        final nickname = member['nickname']?.toString();
        final userFullName = member['userFullName']?.toString();
        final userName = member['userName']?.toString();
        groupMemberNames[userId] =
            nickname ?? userFullName ?? userName ?? userId;
        final headImage = member['headImage']?.toString();
        if (headImage != null && headImage.isNotEmpty) {
          groupMemberAvatars[userId] = headImage;
        }
        // 回填当前用户的群角色（撤回他人权限判定用）
        if (userId == currentUserId) {
          final role = member['memberRole'];
          isGroupOwner.value = role == 1; // 1=群主
          isGroupAdmin.value = role == 2; // 2=管理员
          // feat-group-permissions：回填单人禁言态（决定输入框置灰）
          final mf = member['muteFlag'];
          isGroupMuted.value = mf == 1; // 1=被禁言
        }
      }
      // 已读 N/M 的分母：会话列表接口不带 memberCount，用成员列表回填
      conversation = conversation.copyWith(memberCount: members.length);
      info('✅ 群成员加载完成: ${groupMemberNames.length}人');
      // 群广场审核制：群主/管理员进群聊时拉本群待审申请（顶部横条）
      if (isGroupOwner.value || isGroupAdmin.value) {
        refreshJoinPendingCount();
      }
    } catch (e, s) {
      error('❌ 加载群成员失败: $e', s);
    }
  }

  /// 群广场审核制：拉本群待审申请数（GET /join/requests?groupId=，取待审条数）。
  /// 实现群信息页解耦接口：审批页处理后回这里刷新横条；失败静默。
  @override
  Future<void> refreshJoinPendingCount() async {
    final groupId = conversation.groupId;
    if (!isGroupChat || groupId == null || groupId.isEmpty) return;
    try {
      final result = await _plazaService.joinRequests(groupId);
      if (result.success && result.data != null) {
        joinRequestCount.value = result.data!.where((r) => r.pending).length;
      }
    } catch (_) {
      // 待审数拉取失败静默（横条不展示，不阻塞聊天页）
    }
  }

  /// 关闭顶部申请横条（仅本次会话内）
  void dismissJoinBanner() => joinBannerDismissed.value = true;

  /// 点横条进审批页；返回后刷新待审数（审批完横条自动消失）
  Future<void> openJoinRequests() async {
    final groupId = conversation.groupId;
    if (groupId == null || groupId.isEmpty) return;
    await Get.toNamed(RouterName.groupJoinRequests, arguments: groupId);
    refreshJoinPendingCount();
  }

  /// 校验群聊状态（已解散/已退出/被禁言时禁用输入框）
  ///
  /// feat-group-permissions：综合"群存在 + 在群内 + 禁言态"三维度判定 canSendMessage。
  /// 全员禁言态 allMuted 由本方法回填（服务端批次4在 groupInfo 加该字段）。
  Future<void> _checkGroupStatus() async {
    if (!isGroupChat || conversation.groupId == null) {
      groupStatusReady.value = true;
      return;
    }
    try {
      final currentUserId = _appData.user.value.id;
      // 检查群组信息是否存在（解散返回null）
      final groupInfo = await UserApi.getGroupInfo(
        groupId: conversation.groupId!,
      );
      if (groupInfo == null) {
        canSendMessage.value = false;
        info('⚠️ 群聊已解散，禁用输入: ${conversation.groupId}');
        return;
      }
      // 回填全员禁言开关（字段缺失时降级为 false，等价于"无全员禁言"）
      allGroupMuted.value = groupInfo['allMuted'] == 1;
      // 检查当前用户是否仍在群中（从已加载的成员列表判断）
      if (groupMemberNames.isNotEmpty &&
          !groupMemberNames.containsKey(currentUserId)) {
        canSendMessage.value = false;
        info('⚠️ 用户已不在群聊中，禁用输入: groupId=${conversation.groupId}');
        return;
      }
      // 禁言维度：单人禁言 / 全员禁言(非豁免角色) → 置灰
      final muted = GroupPermissionPolicy.shouldDisableInput(
        isMuted: isGroupMuted.value,
        allMuted: allGroupMuted.value,
        isOwner: isGroupOwner.value,
        isAdmin: isGroupAdmin.value,
      );
      canSendMessage.value = !muted;
      info(
        '🔒 群状态校验: allMuted=${allGroupMuted.value}, isMuted=${isGroupMuted.value}, owner=${isGroupOwner.value}, admin=${isGroupAdmin.value}, canSend=$canSendMessage',
        tag: 'chat',
      );
    } catch (e, s) {
      error('❌ 校验群聊状态失败: $e', s);
    } finally {
      groupStatusReady.value = true;
    }
  }

  /// 获取发送者名称
  String getSenderName(String userId) {
    return senderDisplayName(
      userId: userId,
      currentUserId: _appData.user.value.id,
      isGroupChat: isGroupChat,
      targetUserName: conversation.targetUserName,
      groupMemberNames: groupMemberNames,
    );
  }

  /// 获取发送者头像URL
  String? getSenderAvatar(String userId) {
    return groupMemberAvatars[userId];
  }

  /// 设置消息监听器
  void _setupMessageListeners() {
    // 监听消息状态变化
    _messageStatusSubscription = AppEvent.onMessageStatusChanged.stream.listen((
      MessageStatusChangedModel statusModel,
    ) async {
      info(
        "📊 收到消息状态更新: ${statusModel.messageId} -> ${statusModel.messageStatus.desc}",
        tag: 'chat',
        fields: {
          'msgId': statusModel.messageId,
          'status': statusModel.messageStatus.desc,
        },
      );

      // ✅ 双轨制查找：优先使用clientMsgId查找，其次使用serverMsgId
      int index = -1;
      // 仅当 messageId 不为空时才按 clientMsgId 查找
      // （避免空字符串匹配到第一条无 clientMsgId 的旧消息）
      if (statusModel.messageId.isNotEmpty) {
        index = messages.indexWhere(
          (m) => m.clientMsgId == statusModel.messageId,
        );
      }
      if (index == -1) {
        // 使用 serverMsgId 匹配（适用于已读回执等 clientMsgId 为空的场景）
        final matchById = statusModel.serverMsgId?.isNotEmpty == true
            ? statusModel.serverMsgId!
            : statusModel.messageId;
        if (matchById.isNotEmpty) {
          index = messages.indexWhere((m) => m.msgId == matchById);
        }
      }

      if (index != -1) {
        final oldStatus = messages[index].status;
        final oldMessage = messages[index];

        // 更新消息状态，如果有serverMsgId则同时更新
        // 撤回态(status=withdraw)特殊处理：同时置 type=recall + withdrawStatus=yes，
        // 闭环气泡渲染（message_bubble 按 type==recall 显示"撤回了一条消息"，
        // 仅靠 status=withdraw 不会触发撤回气泡，历史 fire-and-forget 同时改了三者才显示）。
        final isWithdraw = statusModel.messageStatus == MessageStatus.withdraw;
        // status 只升不降（fix-c2c-read-flaky）：迟到的送达 ACK(3)/重复 ACK(1) 不能把
        // 已读(4) 降回未读 —— H5 护了 SDK DB 层，此处护 UI 实时路径，与 MessageMerger 同规则；
        // 失败(-1) 可覆盖未达终态，撤回(5) 视为终态不可降级。
        final applyStatus = MessageMerger.shouldApplyNewStatus(
          oldMessage.status,
          statusModel.messageStatus,
        );
        final mergedStatus = applyStatus
            ? statusModel.messageStatus
            : oldMessage.status;
        ChatMessage updatedMessage = oldMessage.copyWith(
          status: mergedStatus,
          msgId: statusModel.serverMsgId?.isNotEmpty == true
              ? statusModel.serverMsgId
              : oldMessage.msgId,
          type: isWithdraw ? MessageType.recall.code : oldMessage.type,
          withdrawStatus: isWithdraw
              ? MessageWithdrawStatus.yes
              : oldMessage.withdrawStatus,
        );

        messages[index] = updatedMessage;
        info("✅ 状态更新成功: 位置[$index] ${oldStatus.desc} -> ${mergedStatus.desc}");
        info("   clientMsgId: ${updatedMessage.clientMsgId}");
        info("   msgId: ${updatedMessage.msgId}");

        // 群消息发送失败提示（feat-group-permissions：服务端业务码优先，禁言态兜底）
        // 触发场景：已退出群聊 / 群已解散 / 被禁言(服务端 code=-5，SDK 透传到 statusModel.code)。
        // 优先用服务端码（-5 → "您已被禁言"）；码为 null（旧链路/非禁言）则按本地禁言态推断。
        if (statusModel.messageStatus == MessageStatus.fail && isGroupChat) {
          Get.snackbar(
            '发送失败'.tr,
            GroupPermissionPolicy.groupSendFailHint(
              code: statusModel.code,
              isMuted: isGroupMuted.value,
              allMuted: allGroupMuted.value,
              isOwner: isGroupOwner.value,
              isAdmin: isGroupAdmin.value,
            ),
            snackPosition: SnackPosition.TOP,
          );
        }

        // 群撤回成功确认：自己的撤回广播回来 → 清"撤回中"态 + 提示
        // （成功信号复用状态监听链路；失败信号走 onGroupWithdrawResult）
        if (isWithdraw) {
          final confirmedId = updatedMessage.msgId;
          if (confirmedId.isNotEmpty &&
              _withdrawingGroupMsgIds.remove(confirmedId)) {
            _groupWithdrawTimers[confirmedId]?.cancel();
            _groupWithdrawTimers.remove(confirmedId);
            Get.snackbar(
              '提示'.tr,
              '消息已撤回'.tr,
              snackPosition: SnackPosition.TOP,
              duration: const Duration(seconds: 1),
            );
          }
        }

        // ✅ SDK自动处理数据库状态更新，无需手动操作
      } else {
        warning("⚠️ 未找到要更新状态的消息: ${statusModel.messageId}");
        info("📱 当前消息列表:");
        for (int i = 0; i < messages.length; i++) {
          info(
            "   [$i] clientMsgId: ${messages[i].clientMsgId}, msgId: ${messages[i].msgId}, status: ${messages[i].status.desc}",
          );
        }
      }
    });

    // 监听群聊撤回结果（治假成功：服务端拒绝时回滚"撤回中"态）
    _groupWithdrawResultSubscription = AppEvent.onGroupWithdrawResult.stream
        .listen((result) {
          final msgId = result['msgId'] as String? ?? '';
          final success = result['success'] as bool? ?? false;
          final reason = result['reason'] as String? ?? '';
          _handleGroupWithdrawResult(msgId, success, reason);
        });

    // 监听接收到的新消息
    _newMessageSubscription = AppEvent.onMessageReceived.stream.listen((
      ChatMessage message,
    ) {
      info(
        "📨 收到新消息: ${message.content} from: ${message.fromUserId}, chatId: ${message.chatId}",
        tag: 'chat',
        fields: {
          'chatId': message.chatId,
          'from': message.fromUserId,
          'msgId': message.clientMsgId,
        },
      );

      final currentChatId = _getChatId();

      // ✅ 支持群聊：通过chatId判断消息是否属于当前会话
      bool isRelevantMessage;
      if (isGroupChat) {
        // 群聊：检查chatId是否匹配
        isRelevantMessage = message.chatId == currentChatId;
      } else {
        // 单聊：检查from/to是否匹配
        isRelevantMessage =
            message.fromUserId == conversation.targetUserId ||
            message.toUserId == conversation.targetUserId;
      }

      if (isRelevantMessage) {
        // 推送消息不带昵称时用群成员缓存立即回填（避免新消息首帧 id/未知 → 账号闪烁）
        if (isGroupChat &&
            (message.fromNickname == null || message.fromNickname!.isEmpty) &&
            groupMemberNames.containsKey(message.fromUserId)) {
          message = message.copyWith(
            fromNickname: groupMemberNames[message.fromUserId],
          );
        }
        _mergeMessagesIntoCurrentList([message]);
        _scrollToBottom();

        // A1 实时已读：停留在会话页时，收到他人新消息立即上报已读水位线（群聊+单聊），
        // 让发送方无需等接收方重进会话就能实时看到「已读 N/M」（群）或「已读」（单聊）。
        // 修复前仅群聊触发，单聊必须重进会话才补报 →「必须重新进入会话才能看到已读」。
        if (shouldReportRealtimeRead(
          messageFromUserId: message.fromUserId,
          currentUserId: _appData.user.value.id,
          messageMsgId: message.msgId,
        )) {
          _imSdkManager.sendReadReceipt(
            currentChatId,
            message.msgId,
            chatType: isGroupChat ? 2 : 1,
          );
          info(
            '👁️ ${isGroupChat ? '群聊' : '单聊'}页新消息即已读: msgId=${message.msgId}',
          );
        }

        // ✅ SDK自动处理消息保存，无需手动操作

        // ✅ 由于采用了"上下文感知ACK"，WebSocketService 已根据会话打开状态自动发送了正确的ACK
        info(
          "✅ WebSocketService已根据会话状态自动发送ACK，无需重复发送",
          tag: 'chat',
          fields: {'chatId': message.chatId, 'msgId': message.clientMsgId},
        );

        // ✅ 群聊：更新发送者名称缓存
        if (isGroupChat && !groupMemberNames.containsKey(message.fromUserId)) {
          _refreshSenderInfo(message.fromUserId);
        }

        // ✅ 群系统消息(msgFormat=9)：刷新成员与角色态
        // 禁言/全员禁言/转让广播后，全员客户端据此重算 isOwner/isAdmin/mute
        if (isGroupChat && message.type == MessageType.system.code) {
          _loadGroupMembersAndCheckStatus();
        }
      }
    });
  }

  /// 刷新发送者信息
  Future<void> _refreshSenderInfo(String userId) async {
    try {
      final userInfoMap = await UserInfoService.batchGetUserInfo([userId]);
      final userInfo = userInfoMap[userId];
      if (userInfo != null) {
        groupMemberNames[userId] = userInfo.userFullName ?? userInfo.userName;
        if (userInfo.headImage != null && userInfo.headImage!.isNotEmpty) {
          groupMemberAvatars[userId] = userInfo.headImage!;
        }
        groupMemberNames.refresh();
      }
    } catch (e, s) {
      debug('刷新发送者信息失败: $e');
    }
  }

  /// PP-083：把最近一条仍「发送中」的消息置为失败。
  ///
  /// 各发送方法的 catch 原先只打日志 + toast、**不回写状态** ——
  /// 乐观插入的气泡 spinner 一直转，要重进会话才被 `_markStaleSendingAsFailed()` 纠正，
  /// 期间用户既看不出失败、也没有重试入口。
  void _markPendingMessageFailed() {
    final idx = lastSendingMessageIndex(messages);
    if (idx < 0) return;
    messages[idx] = messages[idx].copyWith(status: MessageStatus.fail);
    messages.refresh();
  }

  /// 发送文本消息
  Future<void> sendTextMessage(String content) async {
    if (content.trim().isEmpty) return;
    if (isSending.value) return;

    try {
      isSending.value = true;

      // 打磨核验钩子（见 kPolishSendDelayMs）：默认 0，release 下不生效
      if (kPolishSendDelayMs > 0) {
        info('🧪 [POLISH] 发送在途窗口拉长 ${kPolishSendDelayMs}ms', tag: 'chat');
        await Future<void>.delayed(
          Duration(milliseconds: kPolishSendDelayMs),
        );
      }

      info(
        "📤 准备发送消息: $content, 群聊: $isGroupChat",
        tag: 'chat',
        fields: {'contentLen': content.length, 'isGroup': isGroupChat},
      );

      final currentUserId = _appData.user.value.id;
      final targetUserId = isGroupChat
          ? conversation.groupId!
          : conversation.targetUserId!;
      final chatId = _getChatId();

      final message = ChatMessage(
        clientMsgId: app_uuid.UuidGenerator.generateClientMsgId(),
        msgId: '',
        content: content,
        fromUserId: currentUserId,
        toUserId: targetUserId,
        type: 1,
        status: MessageStatus.sending,
        timestamp: DateTime.now(),
        chatId: chatId,
      );

      // 乐观更新：先加到 UI 列表，避免并发 assignAll 覆盖
      messages.add(message);
      messages.refresh();
      _scrollToBottom(immediate: true);

      // 再通过 SDK 发送（存 DB + 发 WS）
      // 群聊且 @ 了成员时，走携带 atUserIds 的发送路径（proto field 11），否则通用发送
      final atIds = isGroupChat ? parseAtUserIds() : <String>[];
      final sentMessage = (isGroupChat && atIds.isNotEmpty)
          ? await _imSdkManager.sendGroupTextMessageWithMention(
              groupId: conversation.groupId!,
              content: content,
              mentionedUserIds: atIds,
            )
          : await _imSdkManager.sendMessage(message);
      // 发送完成后清除 @ 状态（文本已随消息发出，避免下一条普通消息携带旧 @）
      if (isGroupChat) {
        atMembers.clear();
      }

      if (sentMessage == null) {
        errorDetailed(
          "❌ 发送消息失败",
          tag: 'chat',
          fields: {
            'chatId': chatId,
            'clientMsgId': message.clientMsgId,
            'type': message.type,
          },
        );
        // 把刚加的 sending 消息替换为 failed
        final idx = messages.indexWhere(
          (m) => m.clientMsgId == message.clientMsgId,
        );
        if (idx >= 0)
          messages[idx] = message.copyWith(status: MessageStatus.fail);
        Get.snackbar('发送失败'.tr, '消息发送失败，请重试'.tr, snackPosition: SnackPosition.TOP);
      } else {
        // 用 SDK 返回的完整信息更新（clientMsgId 一致，merge key 不变）
        final idx = messages.indexWhere(
          (m) => m.clientMsgId == message.clientMsgId,
        );
        if (idx >= 0) messages[idx] = sentMessage;
      }

      _scrollToBottom(immediate: true);
    } catch (e, s) {
      errorDetailed(
        "❌ 发送消息异常: $e",
        stackTrace: s,
        tag: 'chat',
        fields: {'chatId': conversation.chatId, 'type': 1},
      );
      Get.snackbar('发送失败'.tr, '发送消息时出现异常'.tr, snackPosition: SnackPosition.TOP);
      _markPendingMessageFailed(); // PP-083
    } finally {
      isSending.value = false;
    }
  }

  // ==================== 多类型消息发送方法 ====================

  /// 通用消息发送助手 — 构造 ChatMessage 并通过 IMSDKManager 发送
  Future<void> _sendMessageByType({
    required int type,
    required String content,
  }) async {
    if (isSending.value) return;

    try {
      isSending.value = true;

      final currentUserId = _appData.user.value.id;
      final targetUserId = isGroupChat
          ? conversation.groupId!
          : conversation.targetUserId!;
      final chatId = _getChatId();

      final message = ChatMessage(
        clientMsgId: app_uuid.UuidGenerator.generateClientMsgId(),
        msgId: '',
        content: content,
        fromUserId: currentUserId,
        toUserId: targetUserId,
        type: type,
        status: MessageStatus.sending,
        timestamp: DateTime.now(),
        chatId: chatId,
      );

      // 乐观更新：先加到 UI 列表
      messages.add(message);
      _scrollToBottom();

      final sentMessage = await _imSdkManager.sendMessage(message);

      if (sentMessage == null) {
        errorDetailed(
          "❌ 发送消息失败(type=$type)",
          tag: 'chat',
          fields: {
            'chatId': chatId,
            'clientMsgId': message.clientMsgId,
            'type': type,
          },
        );
        final idx = messages.indexWhere(
          (m) => m.clientMsgId == message.clientMsgId,
        );
        if (idx >= 0)
          messages[idx] = message.copyWith(status: MessageStatus.fail);
        Get.snackbar('发送失败'.tr, '消息发送失败，请重试'.tr, snackPosition: SnackPosition.TOP);
      } else {
        info(
          "✅ 消息已发送: type=$type, clientMsgId=${sentMessage.clientMsgId}",
          tag: 'chat',
          fields: {
            'chatId': chatId,
            'clientMsgId': sentMessage.clientMsgId,
            'type': type,
          },
        );
        final idx = messages.indexWhere(
          (m) => m.clientMsgId == message.clientMsgId,
        );
        if (idx >= 0) messages[idx] = sentMessage;
      }

      _scrollToBottom();
    } catch (e, s) {
      errorDetailed(
        "❌ 发送消息异常(type=$type): $e",
        stackTrace: s,
        tag: 'chat',
        fields: {'chatId': conversation.chatId, 'type': type},
      );
      Get.snackbar('发送失败'.tr, '发送消息时出现异常'.tr, snackPosition: SnackPosition.TOP);
      _markPendingMessageFailed(); // PP-083
    } finally {
      isSending.value = false;
    }
  }

  /// 发送图片消息
  /// [filePath] 本地图片文件路径
  Future<void> sendImageMessage(
    String filePath, {
    MediaSendQuality quality = MediaSendQuality.compressed,
  }) async {
    if (filePath.isEmpty) return;
    final contentJson = json.encode({
      'filePath': filePath,
      'quality': quality.value,
    });
    await _sendMessageByType(type: 4, content: contentJson);
  }

  Future<void> sendImageMessages(
    List<String> filePaths, {
    MediaSendQuality quality = MediaSendQuality.compressed,
  }) async {
    for (final filePath in filePaths) {
      if (filePath.isEmpty) continue;
      await sendImageMessage(filePath, quality: quality);
    }
  }

  /// 发送语音消息
  /// [filePath] 本地音频文件路径（SDK会自动上传到服务器）
  /// [duration] 录音时长（秒）
  Future<void> sendVoiceMessage(String filePath, {int duration = 0}) async {
    if (filePath.isEmpty) return;
    if (isSending.value) return;

    try {
      isSending.value = true;
      final currentUserId = _appData.user.value.id;
      final targetUserId = isGroupChat
          ? conversation.groupId!
          : conversation.targetUserId!;
      final chatId = isGroupChat
          ? _getChatId()
          : (conversation.chatId ??
                ChatIdUtils.generateC2CChatId(currentUserId, targetUserId));
      final timestamp = DateTime.now();
      final clientMsgId = app_uuid.UuidGenerator.generateClientMsgId();

      final contentJson = json.encode({
        'filePath': filePath,
        'duration': duration,
      });

      final message = ChatMessage(
        clientMsgId: clientMsgId,
        msgId: '',
        content: contentJson,
        fromUserId: currentUserId,
        toUserId: targetUserId,
        type: 2, // 语音消息
        status: MessageStatus.sending,
        timestamp: timestamp,
        chatId: chatId,
      );

      // 乐观更新：先加到 UI 列表
      messages.add(message);
      _scrollToBottom();

      ChatMessage? sentMessage = await _imSdkManager.sendMessage(message);

      if (sentMessage == null) {
        errorDetailed(
          "❌ 发送语音消息失败",
          tag: 'chat',
          fields: {
            'chatId': message.chatId,
            'clientMsgId': message.clientMsgId,
            'duration': duration,
          },
        );
        final idx = messages.indexWhere(
          (m) => m.clientMsgId == message.clientMsgId,
        );
        if (idx >= 0)
          messages[idx] = message.copyWith(status: MessageStatus.fail);
        Get.snackbar('发送失败'.tr, '语音消息发送失败，请重试'.tr, snackPosition: SnackPosition.TOP);
      } else {
        info(
          "✅ 语音消息已发送: duration=${duration}s, clientMsgId=${sentMessage.clientMsgId}",
          tag: 'chat',
          fields: {
            'chatId': sentMessage.chatId,
            'clientMsgId': sentMessage.clientMsgId,
            'duration': duration,
          },
        );
        final idx = messages.indexWhere(
          (m) => m.clientMsgId == message.clientMsgId,
        );
        if (idx >= 0) messages[idx] = sentMessage;
      }

      _scrollToBottom();
    } catch (e, s) {
      errorDetailed(
        "❌ 发送语音消息异常: $e",
        stackTrace: s,
        tag: 'chat',
        fields: {'chatId': conversation.chatId, 'duration': duration},
      );
      Get.snackbar('发送失败'.tr, '发送语音消息时出现异常'.tr, snackPosition: SnackPosition.TOP);
      _markPendingMessageFailed(); // PP-083
    } finally {
      isSending.value = false;
    }
  }

  /// 发送视频消息
  /// [filePath] 本地视频文件路径
  /// [duration] 视频时长（秒）
  /// [thumbnailPath] 本地视频首帧缩略图路径
  Future<void> sendVideoMessage(
    String filePath, {
    int duration = 0,
    String? thumbnailPath,
    MediaSendQuality quality = MediaSendQuality.compressed,
  }) async {
    if (filePath.isEmpty) return;
    final contentJson = json.encode({
      'filePath': filePath,
      'duration': duration,
      'quality': quality.value,
      if (thumbnailPath?.isNotEmpty == true) ...{
        'thumbnailPath': thumbnailPath,
        'localThumbnailPath': thumbnailPath, // 发送端用本地路径即时显示缩略图
      },
    });
    await _sendMessageByType(type: 5, content: contentJson);
  }

  /// 发送文件消息
  /// [filePath] 本地文件路径
  Future<void> sendFileMessage(String filePath) async {
    if (filePath.isEmpty) return;
    await _sendMessageByType(type: 6, content: filePath);
  }

  /// 发送文件消息（带进度回调）
  /// [filePath] 本地文件路径
  /// [fileName] 文件名
  /// [fileSize] 文件大小（字节）
  Future<void> sendFileMessageWithProgress(
    String filePath, {
    String? fileName,
    int? fileSize,
  }) async {
    if (filePath.isEmpty) return;

    _uploadCancelled = false;
    final displayName = fileName ?? filePath.split('/').last;
    final chatId = conversation.chatId;
    if (chatId == null) return;

    final isGroup = conversation.chatType == 2;

    // 设置初始上传状态
    currentUpload.value = {
      'progress': 0.0,
      'fileName': displayName,
      'onCancel': () {
        _uploadCancelled = true;
        currentUpload.value = null;
        Get.snackbar('提示'.tr, '文件上传已取消'.tr, duration: const Duration(seconds: 1));
      },
    };

    try {
      final currentUserId = _appData.user.value.id;
      final targetUserId = conversation.targetUserId ?? '';
      final optimisticClientMsgId =
          app_uuid.UuidGenerator.generateClientMsgId();

      // 乐观更新：先加到 UI 列表
      final optimisticMessage = ChatMessage(
        clientMsgId: optimisticClientMsgId,
        msgId: '',
        content: filePath,
        fromUserId: currentUserId,
        toUserId: targetUserId,
        type: MessageType.file.code,
        status: MessageStatus.sending,
        timestamp: DateTime.now(),
        chatId: chatId,
      );
      messages.add(optimisticMessage);
      _scrollToBottom();

      // 调用SDK真实文件上传，带进度回调
      await _imSdkManager.sendFileMessageEx(
        chatId: chatId,
        filePath: filePath,
        fileName: displayName,
        fileSize: fileSize ?? 0,
        isGroup: isGroup,
        onProgress: (progress) {
          if (_uploadCancelled) return;
          currentUpload.value = {
            'progress': progress,
            'fileName': displayName,
            'onCancel': currentUpload.value?['onCancel'],
          };
        },
        callback: (success, {clientMsgId, serverMsgId, content, errorMsg}) {
          if (!success) {
            errorDetailed(
              '❌ 文件发送失败: $errorMsg',
              tag: 'chat',
              fields: {
                'chatId': chatId,
                'clientMsgId': optimisticClientMsgId,
                'fileName': displayName,
              },
            );
            final idx = messages.indexWhere(
              (m) => m.clientMsgId == optimisticClientMsgId,
            );
            if (idx >= 0)
              messages[idx] = optimisticMessage.copyWith(
                status: MessageStatus.fail,
              );
            Get.snackbar(
              '发送失败'.tr,
              errorMsg ?? '文件发送失败'.tr,
              snackPosition: SnackPosition.TOP,
            );
            return;
          }

          final sentMessage = ChatMessage(
            clientMsgId: clientMsgId ?? optimisticClientMsgId,
            msgId: serverMsgId ?? '',
            content: content ?? filePath,
            fromUserId: currentUserId,
            toUserId: targetUserId,
            type: MessageType.file.code,
            status: MessageStatus.sending,
            timestamp: DateTime.now(),
            chatId: chatId,
          );
          final idx = messages.indexWhere(
            (m) => m.clientMsgId == optimisticClientMsgId,
          );
          if (idx >= 0) messages[idx] = sentMessage;
        },
      );

      if (_uploadCancelled) return;

      currentUpload.value = null;
      info(
        '✅ 文件上传并发送完成: $displayName',
        tag: 'chat',
        fields: {
          'chatId': chatId,
          'clientMsgId': optimisticClientMsgId,
          'fileName': displayName,
        },
      );
    } catch (e, s) {
      errorDetailed(
        '❌ 文件上传失败: $e',
        stackTrace: s,
        tag: 'chat',
        fields: {'chatId': chatId, 'fileName': displayName},
      );
      currentUpload.value = null;
      Get.snackbar('上传失败'.tr, '文件上传失败: @e'.trParams({'e': e.toString()}), snackPosition: SnackPosition.TOP);
    }
  }

  /// 合并转发消息
  /// [targetChatId] 目标会话ID
  /// [mergeContent] 合并后的JSON内容
  /// [sourceChatId] 源会话ID（当前聊天会话ID）
  /// [selectedMsgIds] 选中的消息ID列表
  Future<void> sendMergeForward(
    String targetChatId,
    String mergeContent, {
    String? sourceChatId,
    List<String>? selectedMsgIds,
  }) async {
    if (isSending.value) return;

    try {
      isSending.value = true;

      // ✅ 合并转发走HTTP API（不走WebSocket，后端MsgFormatEnum没有type=11）
      // POST /im-business/api/message/merge-forward
      // Body: { sourceChatId, targetChatId, msgIds, userId }
      if (sourceChatId != null &&
          selectedMsgIds != null &&
          selectedMsgIds.isNotEmpty) {
        final currentUserId = _appData.user.value.id;

        final success = await UserApi.mergeForwardMessage(
          sourceChatId: sourceChatId,
          targetChatId: targetChatId,
          msgIds: selectedMsgIds,
          userId: currentUserId,
        );

        if (success) {
          info(
            '✅ 合并转发消息已发送到: $targetChatId',
            tag: 'chat',
            fields: {
              'sourceChatId': sourceChatId,
              'targetChatId': targetChatId,
              'msgCount': selectedMsgIds.length,
            },
          );
          Get.snackbar(
            '提示'.tr,
            '合并转发成功'.tr,
            snackPosition: SnackPosition.TOP,
            duration: const Duration(seconds: 1),
          );
        } else {
          errorDetailed(
            '❌ 合并转发API返回失败',
            tag: 'chat',
            fields: {
              'sourceChatId': sourceChatId,
              'targetChatId': targetChatId,
              'msgCount': selectedMsgIds.length,
            },
          );
          Get.snackbar('转发失败'.tr, '合并转发消息失败'.tr, snackPosition: SnackPosition.TOP);
        }
      } else {
        // 降级方案：没有sourceChatId/msgIds时，本地构造展示
        info('⚠️ 合并转发缺少源会话信息，仅本地展示');
      }
    } catch (e, s) {
      errorDetailed(
        '❌ 合并转发失败: $e',
        stackTrace: s,
        tag: 'chat',
        fields: {'sourceChatId': sourceChatId, 'targetChatId': targetChatId},
      );
      Get.snackbar('转发失败'.tr, '合并转发消息时出现异常'.tr, snackPosition: SnackPosition.TOP);
    } finally {
      isSending.value = false;
    }
  }

  /// 发送位置消息
  Future<void> sendLocationMessage({
    required double latitude,
    required double longitude,
    String address = '',
  }) async {
    final contentJson = json.encode({
      'lat': latitude,
      'lng': longitude,
      'address': address,
    });
    await _sendMessageByType(type: 3, content: contentJson);
  }

  /// 发送表情消息
  Future<void> sendEmojiMessage({
    required String emojiCode,
    String emojiName = '',
    String emojiUrl = '',
  }) async {
    final contentJson = json.encode({
      'emojiCode': emojiCode,
      'emojiName': emojiName,
      'emojiUrl': emojiUrl,
    });
    await _sendMessageByType(type: 7, content: contentJson);
  }

  /// 发送链接消息
  Future<void> sendLinkMessage({
    required String url,
    required String title,
    String desc = '',
    String imageUrl = '',
  }) async {
    final contentJson = json.encode({
      'url': url,
      'title': title,
      'desc': desc,
      'imageUrl': imageUrl,
    });
    await _sendMessageByType(type: 8, content: contentJson);
  }

  /// 滚动到底部
  void _scrollToBottom({
    bool immediate = false,
    bool ensureAfterMediaLayout = false,
    bool onlyIfUserAtBottom = false,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scrollController.hasClients &&
          (!onlyIfUserAtBottom || !_userScrolledAway)) {
        if (immediate) {
          // reverse ListView：offset 0 = 底部（最新消息）
          scrollController.jumpTo(0);
        } else {
          scrollController.animateTo(
            0,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOut,
          );
        }
      }
    });

    if (!ensureAfterMediaLayout) return;

    for (final delay in const [
      Duration(milliseconds: 120),
      Duration(milliseconds: 320),
      Duration(milliseconds: 700),
    ]) {
      Future.delayed(delay, () {
        if (!scrollController.hasClients) return;
        if (onlyIfUserAtBottom && _userScrolledAway) return;
        scrollController.jumpTo(0);
      });
    }
  }

  void _scrollToBottomAfterInitialLoad() {
    _scrollToBottom(
      immediate: true,
      ensureAfterMediaLayout: true,
      onlyIfUserAtBottom: true,
    );
  }

  /// 跟踪用户是否上滑离开底部（增量合并/已读刷新时尊重用户位置）
  void _setupScrollPositionListener() {
    scrollController.addListener(() {
      if (!scrollController.hasClients) return;
      final position = scrollController.position;
      // reverse ListView：离开底部（offset>0 即向上看历史）
      _userScrolledAway = position.pixels > 24;
    });
  }

  /// 重试发送失败的消息
  ///
  /// Fix 2+4: 使用 SDK 的 resendMessage，跳过已上传的媒体文件
  /// 重发消息更新时间戳为当前时间，移动到列表底部（重发算最新消息）
  void retryMessage(ChatMessage message) {
    if (message.status != MessageStatus.fail) return;
    if (message.clientMsgId.isEmpty) return;

    final now = DateTime.now();

    // 从原位置移除，以新时间戳加到底部
    messages.removeWhere(
      (m) =>
          m.clientMsgId == message.clientMsgId ||
          (message.clientMsgId.isEmpty && m.msgId == message.msgId),
    );
    final retryingMessage = message.copyWith(
      status: MessageStatus.sending,
      timestamp: now,
    );
    messages.add(retryingMessage);
    messages.refresh();
    _scrollToBottom(immediate: true);

    _imSdkManager.retryMessage(message.clientMsgId).then((sentMessage) {
      final idx = messages.indexWhere(
        (m) => m.clientMsgId == message.clientMsgId,
      );
      if (sentMessage == null) {
        if (idx >= 0) {
          messages[idx] = retryingMessage.copyWith(status: MessageStatus.fail);
        }
        Get.snackbar('发送失败'.tr, '消息重试失败，请稍后再试'.tr, snackPosition: SnackPosition.TOP);
      } else {
        if (idx >= 0) {
          // PP-082：`sentMessage` 是 SDK 回调拼出的「壳」（type=0/chatId=''/toUserId=''），
          // 直接替换会让图片/语音/文件消息退化成文本气泡、正文变原始 JSON。
          // 改为以原消息为底合并服务端回执——与正常发送路径的 copyWith 写法一致。
          messages[idx] = mergeRetriedMessage(
            retryingMessage,
            sentMessage,
            timestamp: now,
          );
        }
        // ✅ 重发成功后更新会话列表最近消息
        final chatId = _getChatId();
        final currentUserId = _appData.user.value.id;
        final isGroupMsg = isGroupChat;
        AppEvent.onConversationUpdated.add(
          Conversation(
            name: isGroupMsg ? '' : (conversation.targetUserId ?? ''),
            headImage: 'assets/other_headImage.png',
            lastMessage: retryingMessage.content.length > 20
                ? '${retryingMessage.content.substring(0, 20)}...'
                : retryingMessage.content,
            timestamp: now.toString().substring(11, 16),
            userId: currentUserId,
            unreadCount: 0,
            targetUserId: isGroupMsg ? null : conversation.targetUserId,
            targetUserName: isGroupMsg ? null : conversation.targetUserName,
            targetUserAvatar: isGroupMsg ? null : conversation.targetUserAvatar,
            lastMsgFormat: retryingMessage.type,
            lastMsgId: sentMessage?.clientMsgId ?? message.clientMsgId,
            lastMsgTime: now.millisecondsSinceEpoch,
            chatId: chatId,
            chatType: isGroupMsg ? 2 : 1,
            groupId: isGroupMsg ? conversation.groupId : null,
            lastMessageSenderName: isGroupMsg ? '我'.tr : null,
          ),
        );
      }
      _scrollToBottom();
    });
  }

  /// 从本地数据库和服务端加载历史消息
  /// 刷新单条消息（媒体下载完成后调用，从DB读取最新的content并更新气泡）
  Future<void> _refreshSingleMessage(String msgId) async {
    try {
      final chatId = _getChatId();
      final dbMessages = await _imSdkManager.getMessagesByChatId(
        chatId,
        limit: 200,
      );
      final updated = dbMessages
          .where((m) => m.msgId == msgId || m.clientMsgId == msgId)
          .firstOrNull;
      if (updated == null) return;

      final idx = messages.indexWhere(
        (m) => m.msgId == msgId || m.clientMsgId == msgId,
      );
      if (idx != -1) {
        messages[idx] = updated;
        messages.refresh();
      }
    } catch (e, s) {
      info('⚠️ 刷新单条消息失败: $e');
    }
  }

  Future<void> _loadHistoryMessages() async {
    try {
      final chatId = _getChatId();
      info('[Chat] 📚 开始加载历史消息, chatId=$chatId, isGroupChat=$isGroupChat');

      if (isGroupChat) {
        info('[Chat] 📚 加载本地群聊消息: chatId=$chatId');
        final localMessages = await _imSdkManager.getLatestMessagesByChatId(
          chatId,
          limit: 50,
        );

        info('[Chat] 📚 本地群聊消息数量: ${localMessages.length}');
        for (int i = 0; i < localMessages.length; i++) {
          final m = localMessages[i];
          info(
            '[Chat]   [$i] clientMsgId=${m.clientMsgId}, msgId=${m.msgId}, type=${m.type}, status=${m.status.desc}, fromUserId=${m.fromUserId}, content长度=${m.content.length}',
          );
        }

        if (localMessages.isNotEmpty) {
          info('[Chat] ✅ 从本地加载 ${localMessages.length} 条群聊历史消息');
          _mergeMessagesIntoCurrentList(localMessages, replace: true);
          _scrollToBottomAfterInitialLoad();
          // readCount 已本地持久化（SDK messages.readCount 列）：本地消息直接展示已读数。
          // 进群只增量拉新（本地最后 msgId 游标）+ 增量查询对齐 readCount，不再全量拉最新页，
          // 避免整屏重建的「视觉刷新」与大群读放大。
          // 游标取最新一条有 msgId 的消息（本地 DESC 最新在前，从 index 0 向下扫）：
          // 修复前从 length-1（最旧）倒扫，取到的是最旧非空 msgId → 增量拉新实为重拉旧页；
          // 本地最后一条若为发送未回填（msgId 空）则跳过，取最新非空；
          // 传空串会被服务端当成无游标全量拉取，造成重复合并。
          String lastMsgId = '';
          for (int i = 0; i < localMessages.length; i++) {
            if (localMessages[i].msgId.isNotEmpty) {
              lastMsgId = localMessages[i].msgId;
              break;
            }
          }
          await Future.wait([
            _syncLatestGroupHistoryFromServer(
              chatId,
              hadLocalMessages: true,
              lastMsgId: lastMsgId,
            ),
            _syncGroupReadCounts(chatId),
          ]);
        } else {
          info('[Chat] 💭 本地无群聊历史消息，全量拉取一次');
          await _syncLatestGroupHistoryFromServer(
            chatId,
            hadLocalMessages: false,
            lastMsgId: null,
          );
        }
        return;
      }

      final currentUserId = _appData.user.value.id;
      final targetUserId = conversation.targetUserId;

      if (targetUserId == null || targetUserId.isEmpty) {
        error('[Chat] ❌ 目标用户ID为空，无法加载历史消息');
        return;
      }

      // 打印调试信息
      _debugChatInfo();

      info(
        '[Chat] 📚 加载本地C2C消息: chatId=$chatId, currentUserId=$currentUserId, targetUserId=$targetUserId',
      );
      final localMessages = await _imSdkManager.getLatestMessagesByChatId(
        chatId,
        limit: 50,
      );

      info('[Chat] 📚 本地C2C消息数量: ${localMessages.length}');
      for (int i = 0; i < localMessages.length; i++) {
        final m = localMessages[i];
        info(
          '[Chat]   [$i] clientMsgId=${m.clientMsgId}, msgId=${m.msgId}, type=${m.type}, status=${m.status.desc}, fromUserId=${m.fromUserId}, content长度=${m.content.length}',
        );
      }

      if (localMessages.isNotEmpty) {
        info('[Chat] ✅ 从本地加载 ${localMessages.length} 条历史消息');
        _mergeMessagesIntoCurrentList(localMessages, replace: true);
        _scrollToBottomAfterInitialLoad();
      } else {
        info('[Chat] 💭 本地无历史消息');
      }

      // 增量同步：传本地最新一条有 msgId 的消息，只拉新消息。
      // getLatestMessagesByChatId 固定 timestamp DESC（最新在前）——
      // 修复前取 localMessages.last.msgId 会把「最旧」当游标，每次重进都重拉约 49 条旧消息，
      // 配合历史行 msgStatus 合并把已读降回未读；后改 first.msgId 但最新条可能未回填 msgId
      // （发送中/失败），空串会被服务端当无游标 + reverse:false 拉最旧一页 → 从最新向下扫第一条非空。
      String? lastMsgId;
      for (int i = 0; i < localMessages.length; i++) {
        if (localMessages[i].msgId.isNotEmpty) {
          lastMsgId = localMessages[i].msgId;
          break;
        }
      }
      info('[Chat] 🌐 开始增量同步服务端最新历史, lastMsgId=$lastMsgId');
      await _syncLatestHistoryFromServer(
        chatId,
        hadLocalMessages: localMessages.isNotEmpty,
        lastMsgId: lastMsgId,
      );
    } catch (e, s) {
      error('[Chat] ❌ 加载历史消息失败: $e', s);
    }
  }

  Future<void> _syncLatestGroupHistoryFromServer(
    String chatId, {
    required bool hadLocalMessages,
    String? lastMsgId,
  }) async {
    try {
      info('🌐 增量同步服务端群聊历史，chatId: $chatId, lastMsgId: $lastMsgId');
      // lastMsgId=null 全量刷新用最新页（reverse=true）；
      // 未来游标增量场景才用 reverse=false。
      final serverMessages = await _imSdkManager.fetchGroupHistory(
        chatId: chatId,
        pageSize: 50,
        lastMsgId: lastMsgId,
        reverse: lastMsgId == null,
      );

      if (serverMessages.isEmpty) {
        info('💭 服务端没有返回新消息');
        return;
      }

      _mergeMessagesIntoCurrentList(
        serverMessages,
        replace: !hadLocalMessages && messages.isEmpty,
      );
      _scrollToBottomAfterInitialLoad();
      info('✅ 群聊历史增量同步完成: ${serverMessages.length} 条');
    } catch (e, s) {
      error('❌ 同步群聊历史失败: $e', s);
    }
  }

  /// 群已读增量对齐：按当前列表 msgId 区间调增量查询接口，仅更新 readCount。
  /// 替代旧的全量重拉最新页（readCount 已本地持久化，无需整表重建）。
  Future<void> _syncGroupReadCounts(String chatId) async {
    try {
      if (messages.isEmpty) return;
      final msgIds =
          messages
              .map((m) => int.tryParse(m.msgId ?? ''))
              .whereType<int>()
              .toList()
            ..sort();
      if (msgIds.isEmpty) return;

      info(
        '👁️ 群已读增量查询: from=${msgIds.first} to=${msgIds.last}, '
        '消息数=${messages.length}, msgId空=${messages.where((m) => m.msgId.isEmpty).length}',
      );
      final readCounts = await _imSdkManager.fetchGroupReadCounts(
        chatId: chatId,
        fromMsgId: msgIds.first.toString(),
        toMsgId: msgIds.last.toString(),
      );
      info('👁️ 群已读增量返回: ${readCounts.length} 条');
      if (readCounts.isEmpty) return;

      final byMsgId = {
        for (final e in readCounts)
          e['msgId']?.toString(): e['readCount'] as int?,
      };
      bool changed = false;
      final updatedMessages = <ChatMessage>[];
      for (int i = 0; i < messages.length; i++) {
        final newCount = byMsgId[messages[i].msgId];
        if (newCount != null && messages[i].readCount != newCount) {
          messages[i] = messages[i].copyWith(readCount: newCount);
          updatedMessages.add(messages[i]);
          changed = true;
        }
      }
      info('👁️ 群已读增量对齐: 更新=$changed 条');
      if (changed) messages.refresh();
      // 已读快照落库：重进会话直接展示持久化值，避免每次进群先 0 后 N 的闪烁。
      for (final m in updatedMessages) {
        await _imSdkManager.persistMessageReadCount(m);
      }
      info('👁️ 群已读增量对齐完成: ${readCounts.length} 条');
    } catch (e, s) {
      error(
        '❌ 群已读增量查询失败: $e, stack=${s.toString().split('\n').take(3).join(' | ')}',
      );
    }
  }

  Future<void> _syncLatestHistoryFromServer(
    String chatId, {
    required bool hadLocalMessages,
    String? lastMsgId,
  }) async {
    try {
      info('[Chat] 🌐 增量同步服务端最新历史，chatId: $chatId, lastMsgId: $lastMsgId');
      // reverse=false: 只拉 lastMsgId 之后的新消息
      final serverMessages = await _imSdkManager.fetchC2CHistory(
        chatId: chatId,
        pageSize: 50,
        lastMsgId: lastMsgId,
        reverse: false,
      );

      if (serverMessages.isEmpty) {
        info('[Chat] 💭 服务端没有返回新消息');
        if (!hadLocalMessages) {
          await _loadHistoryFromServer();
        }
        return;
      }

      info(
        '[Chat] 🌐 服务端返回 ${serverMessages.length} 条新消息, replace=${!hadLocalMessages && messages.isEmpty}',
      );
      _mergeMessagesIntoCurrentList(
        serverMessages,
        replace: !hadLocalMessages && messages.isEmpty,
      );
      _scrollToBottomAfterInitialLoad();
      info('[Chat] ✅ 服务端历史增量同步完成: ${serverMessages.length} 条');
    } catch (e, s) {
      error('❌ 同步服务端最新历史失败: $e', s);
      if (!hadLocalMessages && messages.isEmpty) {
        await _loadC2CChatHistoryFromServer();
      }
    }
  }

  /// 从本地 DB 加载最新消息（时间倒序），用于断网时补齐最新消息
  Future<void> _loadLatestLocalMessages(String chatId) async {
    try {
      final latestMessages = await _imSdkManager.getLatestMessagesByChatId(
        chatId,
        limit: 50,
      );
      if (latestMessages.isNotEmpty) {
        info('[Chat] 📥 本地最新消息补齐: ${latestMessages.length} 条');
        _mergeMessagesIntoCurrentList(latestMessages, replace: false);
        _scrollToBottomAfterInitialLoad();
      }
    } catch (e, s) {
      error('[Chat] ❌ 加载本地最新消息失败: $e', s);
    }
  }

  void _mergeMessagesIntoCurrentList(
    List<ChatMessage> incoming, {
    bool replace = false,
  }) {
    info(
      '[Chat] 🔀 _mergeMessagesIntoCurrentList: incoming=${incoming.length}条, replace=$replace, 当前列表=${messages.length}条',
    );
    // 合并去重算法已抽到 MessageMerger（纯函数，便于单测），见
    // lib/screens/chat/utils/message_merger.dart；
    // replace 重载（离线同步/通话返回）时把跳转锚点保护行重新并入（根因4）
    final sorted = mergeWithProtectedRow(
      messages,
      incoming,
      protectedRow: _jumpAnchorMessage,
      replace: replace,
    );
    info('[Chat] 🔀 合并结果: ${sorted.length} 条消息');
    messages.assignAll(sorted);
  }

  /// 将仍处于 sending 状态的消息标记为 failed（仅更新UI列表，DB已由SDK在连接时自动处理）
  void _markStaleSendingAsFailed() {
    int count = 0;
    for (int i = 0; i < messages.length; i++) {
      final msg = messages[i];
      if (msg.status == MessageStatus.sending &&
          msg.fromUserId == _appData.user.value.id) {
        messages[i] = msg.copyWith(status: MessageStatus.fail);
        count++;
      }
    }
    if (count > 0) {
      messages.refresh();
      info('[Chat] ✅ UI层标记 $count 条过期 sending 消息为 fail');
    }
  }

  /// 调试信息输出
  void _debugChatInfo() {
    info('🔍 ========== 聊天调试信息 ==========');
    info('🆔 当前用户ID: ${_appData.user.value.id}');
    info('🎯 目标用户ID: ${conversation.targetUserId}');
    info('💬 会话名称: ${conversation.targetUserName}');
    info('🔗 会话chatId: ${conversation.chatId}');
    info('📊 WebSocket状态: ${AppEvent.webSocketStatus.value}');
    info('📱 当前消息数量: ${messages.length}');

    // 检查IM SDK连接状态
    info('🔗 IM SDK连接状态: ${_imSdkManager.isInitialized ? "已初始化" : "未初始化"}');

    info('🔍 =====================================');
  }

  /// 从服务端加载C2C聊天历史记录（新接口，用于卸载重装后恢复聊天记录）
  Future<void> _loadC2CChatHistoryFromServer() async {
    try {
      final currentUserId = _appData.user.value.id;
      final targetUserId = conversation.targetUserId!;

      final chatId =
          conversation.chatId ??
          ChatIdUtils.generateC2CChatId(currentUserId, targetUserId);

      info('🌐 从服务端获取C2C聊天历史记录，chatId: $chatId');

      // 走 SDK 方法：自动存入本地 DB
      final serverMessages = await _imSdkManager.fetchC2CHistory(
        chatId: chatId,
        pageSize: 50,
      );

      if (serverMessages.isNotEmpty) {
        serverMessages.sort((a, b) => a.timestamp.compareTo(b.timestamp));
        _mergeMessagesIntoCurrentList(
          serverMessages,
          replace: messages.isEmpty,
        );
        _scrollToBottomAfterInitialLoad();

        info('✅ 成功加载 ${serverMessages.length} 条C2C聊天历史记录');
      } else {
        info('💭 服务端没有返回C2C聊天历史记录，尝试使用旧接口...');
        await _loadHistoryFromServer();
      }
    } catch (e, s) {
      error('❌ 从服务端加载C2C聊天历史记录异常: $e', s);
      try {
        await _loadHistoryFromServer();
      } catch (e2, s2) {
        error('❌ 使用旧接口加载历史消息也失败: $e2', s2);
      }
    }
  }

  /// 将C2C历史接口返回的消息数据转换为ChatMessage对象
  ChatMessage? _convertC2CHistoryMessageToChatMessage(
    Map<String, dynamic> msgData,
    String chatId,
  ) {
    try {
      final msgId = msgData['msgId']?.toString() ?? '';
      final msgContent = msgData['msgContent']?.toString() ?? '';
      final fromUserId = msgData['fromUserId']?.toString() ?? '';
      final toUserId = msgData['toUserId']?.toString() ?? '';
      final msgFormat = msgData['msgFormat'] as int? ?? 1;
      final msgCreateTime = msgData['msgCreateTime'] as int? ?? 0;
      final msgStatus = msgData['msgStatus'] as int? ?? 4; // 默认已读
      final withdrawFlag = msgData['withdrawFlag'] as int? ?? 0;

      return ChatMessage(
        clientMsgId: '',
        msgId: msgId,
        fromUserId: fromUserId,
        toUserId: toUserId,
        content: msgContent,
        timestamp: DateTime.fromMillisecondsSinceEpoch(msgCreateTime),
        type: msgFormat,
        status: _convertMsgStatusToMessageStatus(msgStatus),
        chatId: chatId,
        withdrawStatus: withdrawFlag == 1
            ? MessageWithdrawStatus.yes
            : MessageWithdrawStatus.no,
      );
    } catch (e, s) {
      error('❌ 转换C2C历史消息失败: $e, 消息数据: $msgData', s);
      return null;
    }
  }

  /// 从服务端加载历史消息（旧接口，作为备用）
  Future<void> _loadHistoryFromServer({String? lastMsgId}) async {
    try {
      final currentUserId = _appData.user.value.id;
      final targetUserId = conversation.targetUserId!;

      final chatId =
          conversation.chatId ??
          ChatIdUtils.generateC2CChatId(currentUserId, targetUserId);

      info('🌐 从服务端获取历史消息，chatId: $chatId, lastMsgId: $lastMsgId');

      // 走 SDK 方法：自动存入本地 DB
      final serverMessages = await _imSdkManager.fetchC2CHistory(
        chatId: chatId,
        lastMsgId: lastMsgId,
        pageSize: 50,
      );

      if (serverMessages.isNotEmpty) {
        info('✅ 从服务端获取 ${serverMessages.length} 条历史消息');

        if (lastMsgId == null) {
          _mergeMessagesIntoCurrentList(
            serverMessages,
            replace: messages.isEmpty,
          );
          _scrollToBottomAfterInitialLoad();
        } else {
          _mergeMessagesIntoCurrentList(serverMessages);
        }
      } else {
        info('💭 服务端没有更多历史消息');
      }
    } catch (e, s) {
      error('❌ 从服务端加载历史消息异常: $e', s);
    }
  }

  /// 加载更多历史消息（上拉加载）
  Future<void> loadMoreHistoryMessages() async {
    if (messages.isEmpty) return;
    if (isLoadingMore.value || !hasMoreHistory.value) return;

    isLoadingMore.value = true;

    try {
      // 获取最早的消息ID作为分页参数
      final oldestMsgId = messages.first.msgId;
      info('🔄 加载更多历史消息，最早消息ID: $oldestMsgId');

      // 保存当前滚动位置，用于加载后恢复
      final previousMsgCount = messages.length;
      final chatId = _getChatId();

      if (isGroupChat) {
        final serverMessages = await _imSdkManager.fetchGroupHistory(
          chatId: chatId,
          lastMsgId: oldestMsgId,
          pageSize: 50,
        );
        if (serverMessages.isNotEmpty) {
          _mergeMessagesIntoCurrentList(serverMessages);
        }
        if (serverMessages.length < 50) {
          hasMoreHistory.value = false;
        }
      } else {
        await _loadHistoryFromServer(lastMsgId: oldestMsgId);
        final newMsgCount = messages.length - previousMsgCount;
        if (newMsgCount < 50) {
          hasMoreHistory.value = false;
          info('📄 没有更多历史消息了');
        }
      }
    } catch (e, s) {
      error('❌ 加载更多历史消息失败: $e', s);
    } finally {
      isLoadingMore.value = false;
    }
  }

  /// 设置软键盘监听器，当软键盘弹出时智能滚动
  void _setupKeyboardListener() {
    // 创建并添加键盘观察者
    _keyboardObserver = _KeyboardObserver(
      onKeyboardShow: () {
        // 键盘弹出是渐进动画，需要多帧持续滚动到底部确保消息不被遮挡
        _scrollToBottomDuringKeyboard();
      },
    );
    WidgetsBinding.instance.addObserver(_keyboardObserver!);
  }

  /// 键盘弹出期间持续滚动到底部（覆盖键盘动画全程约300ms）
  void _scrollToBottomDuringKeyboard() {
    // 立即跳一次
    if (scrollController.hasClients) {
      scrollController.jumpTo(0);
    }
    // 键盘动画约250-300ms，在动画过程中多次跳到底部
    for (final delay in const [
      Duration(milliseconds: 50),
      Duration(milliseconds: 100),
      Duration(milliseconds: 150),
      Duration(milliseconds: 200),
      Duration(milliseconds: 300),
      Duration(milliseconds: 400),
    ]) {
      Future.delayed(delay, () {
        if (scrollController.hasClients) {
          scrollController.jumpTo(0);
        }
      });
    }
  }

  /// 智能滚动，确保最后一条消息可见
  void scrollToShowLastMessage() {
    _scrollToBottom(immediate: true);
  }

  /// 获取对方用户信息（用于显示头像和昵称）
  Future<void> _loadTargetUserInfo() async {
    final targetUserId = conversation.targetUserId;
    if (targetUserId == null || targetUserId.isEmpty) {
      info('⚠️ 无法获取对方用户信息，targetUserId为空');
      return;
    }

    try {
      info('🔍 获取对方用户信息: $targetUserId');

      // ✅ 使用缓存优先的策略获取用户信息
      final userInfoMap = await UserInfoService.batchGetUserInfo([
        targetUserId,
      ]);

      if (userInfoMap.containsKey(targetUserId)) {
        targetUserInfo.value = userInfoMap[targetUserId];
        info('✅ 成功获取对方用户信息: ${targetUserInfo.value?.userName}');
      } else {
        info('⚠️ 未找到对方用户信息: $targetUserId');
      }
    } catch (e, s) {
      error('❌ 获取对方用户信息失败: $e', s);
    }
  }

  // ==================== 第四阶段新增功能 ====================

  /// 进入聊天页时发送已读回执（水位线机制）
  void _sendReadReceiptOnEnter() {
    if (messages.isEmpty) return;

    // 找到对方发送的最后一条消息（不是自己发的）。
    // 走查12项#8：系统提示（fromUserId=0，仅存客户端本地、服务端无记录）不能
    // 作已读锚点——其 msgId 会虚高水位线，永久误判他人后续消息为已读。
    final currentUserId = _appData.user.value.id;
    String? targetMsgId;

    for (int i = messages.length - 1; i >= 0; i--) {
      final msg = messages[i];
      if (msg.fromUserId != currentUserId &&
          msg.msgId.isNotEmpty &&
          !isSystemTipSender(msg.fromUserId)) {
        targetMsgId = msg.msgId;
        break;
      }
    }

    if (targetMsgId != null) {
      final chatId = conversation.chatId;
      // 空保护：从收藏页等入口手拼的 Conversation 可能没有 chatId，
      // 原 `chatId!` 直接崩（收藏跳转定位失效根因），安全跳过已读回执即可
      if (chatId == null || chatId.isEmpty) {
        info('⚠️ 会话缺少 chatId，跳过已读回执（不影响收藏跳转定位）');
        return;
      }
      final chatType = isGroupChat ? 2 : 1;
      _imSdkManager.sendReadReceipt(chatId, targetMsgId, chatType: chatType);
      info('✅ 进入聊天页已发送已读回执: lastMsgId=$targetMsgId, chatType=$chatType');
    } else {
      info('ℹ️ 没有对方发送的消息，跳过已读回执');
    }
  }

  /// 设置对方输入状态监听
  void _setupTypingStatusListener() {
    _typingStatusSubscription = AppEvent.onTypingStatusChanged.stream.listen((
      data,
    ) {
      final fromUserId = data['fromUserId'] as String? ?? '';
      final typingType = data['typingType'] as int? ?? 0;

      // 只处理当前会话对方的输入状态
      if (fromUserId == conversation.targetUserId) {
        if (typingType > 0) {
          isOtherTyping.value = true;
          // 取消旧的清除Timer，避免多个delay累积竞争
          _typingClearTimer?.cancel();
          // 5秒后自动清除输入状态
          _typingClearTimer = Timer(const Duration(seconds: 5), () {
            isOtherTyping.value = false;
          });
        } else {
          // 对方停止输入，立即取消Timer并清除状态
          _typingClearTimer?.cancel();
          isOtherTyping.value = false;
        }
        info(
          '⌨️ 对方输入状态: typingType=$typingType, isOtherTyping=${isOtherTyping.value}',
        );
      }
    });
  }

  /// 设置已读回执监听
  void _setupReadReceiptListener() {
    _readReceiptSubscription = AppEvent.onReadReceiptReceived.stream.listen((
      data,
    ) {
      final receiptChatId = data['chatId'] as String? ?? '';
      final fromUserId = data['fromUserId'] as String? ?? '';
      final lastReadMsgId = data['lastReadMsgId'] as String? ?? '';
      final chatType = data['chatType'] as int? ?? 1;

      // 只处理当前会话的已读回执
      if (receiptChatId == conversation.chatId) {
        info(
          '👁️ 收到已读回执: fromUserId=$fromUserId, lastReadMsgId=$lastReadMsgId, chatType=$chatType',
        );

        // 群聊：A1 实时已读——收到回执后防抖重拉最新页（服务端权威 readCount，
        // 避免本地 +1 与历史合并叠加造成双计，也覆盖发送瞬间 msgId 尚未回填的消息）
        if (isGroupChat && chatType == 2) {
          _scheduleGroupReadRefresh();
          return;
        }

        // 刷新消息列表中已读状态（更新消息气泡）
        _refreshMessageReadStatus(lastReadMsgId);
      }
    });
  }

  /// A1 实时已读：群已读回执触发一次防抖的最新页重拉。
  /// 首条回执立即增量查询（低延迟），800ms 冷却内合并突发回执；
  /// 服务端返回权威 readCount，按 msgId 局部更新气泡，不再全量重拉。
  void _scheduleGroupReadRefresh() {
    if (_groupReadRefreshTimer?.isActive == true) return;
    final chatId = _getChatId();
    info('👁️ 群已读回执触发增量刷新: chatId=$chatId');
    _syncGroupReadCounts(chatId);
    _groupReadRefreshTimer = Timer(const Duration(milliseconds: 800), () {
      _groupReadRefreshTimer = null;
    });
  }

  /// 刷新消息列表中的已读状态
  void _refreshMessageReadStatus(String lastReadMsgId) {
    // 群聊：已读状态由服务端 readCount 表达（feat-group-read-count），不本地推断「一人读即双勾」
    if (isGroupChat) {
      return;
    }
    try {
      final lastId = int.tryParse(lastReadMsgId);
      if (lastId == null || lastId <= 0) return;

      // 遍历当前消息列表，更新已读状态
      for (int i = 0; i < messages.length; i++) {
        final msg = messages[i];
        final msgIdInt = int.tryParse(msg.msgId ?? '');
        if (msgIdInt != null && msgIdInt > 0 && msgIdInt <= lastId) {
          // 发送方发送的消息被对方已读 → 更新状态为 4（已读）
          if (msg.fromUserId == _appData.user.value.id) {
            if (msg.status != MessageStatus.readed) {
              messages[i] = msg.copyWith(status: MessageStatus.readed);
              info('👁️ 更新消息已读状态: msgId=${msg.msgId}');
            }
          }
        }
      }
      // 触发UI刷新
      messages.refresh();
    } catch (e, s) {
      info('刷新消息已读状态失败: $e');
    }
  }

  /// 打开群消息已读/未读详情（feat-group-read-count，钉钉模式）
  Future<void> openReadDetail(ChatMessage message) async {
    if (!isGroupChat || message.msgId.isEmpty) return;
    final chatId = conversation.chatId;
    if (chatId == null || chatId.isEmpty) return;
    info('👁️ 打开已读详情: msgId=${message.msgId}');
    try {
      final detail = await _imSdkManager.fetchGroupReadDetail(
        chatId: chatId,
        msgId: message.msgId,
      );
      if (detail == null) {
        info('❌ 已读详情为空');
        return;
      }
      Get.to<void>(
        () => MessageReadDetailPage(detail: detail, msgId: message.msgId),
      );
    } catch (e, s) {
      error('❌ 打开已读详情失败: $e', s);
    }
  }

  /// 通知对方正在输入（3秒节流）
  void notifyTyping() {
    final targetUserId = conversation.targetUserId;
    if (targetUserId == null || targetUserId.isEmpty) return;

    // 如果已有活跃的节流Timer，跳过本次发送
    if (_typingNotifyTimer?.isActive == true) return;

    _imSdkManager.notifyTyping(targetUserId, 1);

    // 启动3秒节流Timer，期间不再重复发送
    _typingNotifyTimer = Timer(const Duration(seconds: 3), () {
      // Timer到期后自动取消，下次输入可再次发送
    });
  }

  /// 设置引用回复的消息
  void setReplyingTo(ChatMessage message) {
    replyingToMessage.value = message;
  }

  /// 取消引用回复
  void cancelReply() {
    replyingToMessage.value = null;
  }

  /// 发送带引用回复的消息
  Future<void> sendReplyMessage(String content) async {
    final replyTo = replyingToMessage.value;
    if (replyTo == null) {
      // 没有引用消息，当普通消息发送
      await sendTextMessage(content);
      return;
    }

    if (content.trim().isEmpty) return;
    if (isSending.value) return;

    try {
      isSending.value = true;
      final currentUserId = _appData.user.value.id;
      final targetUserId = isGroupChat
          ? conversation.groupId!
          : conversation.targetUserId!;
      final chatId = isGroupChat
          ? _getChatId()
          : (conversation.chatId ??
                ChatIdUtils.generateC2CChatId(currentUserId, targetUserId));

      // 引用摘要按消息真实形态生成：图片/语音/文件/位置/链接各显其形，不泄漏原始 JSON
      final replyPreview = messageContentSummary(replyTo.content, replyTo.type);
      // CH7W-018：按用户感知字符截断（超长补省略号），emoji 边界不产生半个字符
      final previewBody = truncateChars(replyPreview, 50);
      // CH7W-006（发送端）：把昵称写入引用摘要前缀「昵称: 摘要」，供对端/历史消息
      // 在无昵称缓存时兜底；自己引用自己不加「我: 」前缀（对端视角无意义，
      // 渲染端标题行已解析）。
      final replyUserName = replyTo.fromUserId == currentUserId
          ? null
          : getSenderName(replyTo.fromUserId);
      final replyToContent = (replyUserName == null || replyUserName.isEmpty)
          ? previewBody
          : '$replyUserName: $previewBody';

      final clientMsgId = app_uuid.UuidGenerator.generateClientMsgId();
      final message = ChatMessage(
        clientMsgId: clientMsgId,
        msgId: '',
        content: content,
        fromUserId: currentUserId,
        toUserId: targetUserId,
        type: 1, // 文本消息
        status: MessageStatus.sending,
        timestamp: DateTime.now(),
        chatId: chatId,
        replyToMsgId: replyTo.msgId,
        replyToContent: replyToContent,
        replyToUser: replyTo.fromUserId,
      );

      // 乐观更新：先加到 UI 列表
      messages.add(message);
      _scrollToBottom();

      // 群聊 + 携带 @ 时走 mention 路径（同时携带引用回复字段），避免 @ 信息丢失
      final atIds = isGroupChat ? parseAtUserIds() : <String>[];
      final ChatMessage? sentMessage = (isGroupChat && atIds.isNotEmpty)
          ? await _imSdkManager.sendGroupTextMessageWithMention(
              groupId: conversation.groupId!,
              content: content,
              mentionedUserIds: atIds,
              replyToMsgId: message.replyToMsgId,
              replyToContent: message.replyToContent,
              replyToUser: message.replyToUser,
            )
          : await _imSdkManager.sendMessage(message);
      // 发送完成后清除 @ 状态（文本已随消息发出，避免下一条普通消息携带旧 @）
      if (isGroupChat) {
        atMembers.clear();
      }
      if (sentMessage == null) {
        final idx = messages.indexWhere((m) => m.clientMsgId == clientMsgId);
        if (idx >= 0)
          messages[idx] = message.copyWith(status: MessageStatus.fail);
        Get.snackbar('发送失败'.tr, '回复消息发送失败，请重试'.tr, snackPosition: SnackPosition.TOP);
      } else {
        final idx = messages.indexWhere((m) => m.clientMsgId == clientMsgId);
        if (idx >= 0) messages[idx] = sentMessage;
      }

      // 清除引用状态
      replyingToMessage.value = null;
      _scrollToBottom();
    } catch (e, s) {
      error('❌ 发送引用回复消息异常: $e', s);
      Get.snackbar('发送失败'.tr, '发送消息时出现异常'.tr, snackPosition: SnackPosition.TOP);
      _markPendingMessageFailed(); // PP-083
    } finally {
      isSending.value = false;
    }
  }

  /// 切换消息收藏状态
  Future<void> toggleFavorite(String msgId) async {
    // 找到对应的消息以获取详细信息
    final message = messages.firstWhereOrNull((m) => m.msgId == msgId);

    if (favoriteMessageIds.contains(msgId)) {
      favoriteMessageIds.remove(msgId);
      // 本地数据库
      await _imSdkManager.setMessageFavorite(msgId, false);
      // 服务端持久化（异步，不阻塞UI）
      UserApi.removeFavorite(msgId: msgId).catchError((e) {
        debug('服务端取消收藏失败: $e');
      });
      Get.snackbar(
        '提示'.tr,
        '已取消收藏'.tr,
        snackPosition: SnackPosition.TOP,
        duration: const Duration(seconds: 1),
      );
    } else {
      favoriteMessageIds.add(msgId);
      // 本地数据库
      await _imSdkManager.setMessageFavorite(msgId, true);
      // 服务端持久化（异步，不阻塞UI）
      if (message != null) {
        UserApi.addFavorite(
          msgId: msgId,
          fromUserId: message.fromUserId,
          toUserId: message.toUserId,
          chatId: conversation.chatId,
          msgType: message.type,
          msgContent: message.content,
          groupId: conversation.chatType == 2 ? conversation.groupId : null,
        ).catchError((e) {
          debug('服务端收藏失败: $e');
        });
      }
      Get.snackbar(
        '提示'.tr,
        '已收藏'.tr,
        snackPosition: SnackPosition.TOP,
        duration: const Duration(seconds: 1),
      );
    }
  }

  /// 切换搜索模式
  void toggleSearch() {
    isSearchMode.value = !isSearchMode.value;
    if (!isSearchMode.value) {
      searchResults.clear();
      searchKeyword.value = '';
      highlightedMsgId.value = '';
    }
  }

  /// 搜索聊天内消息（防抖）
  void searchMessages(String keyword) {
    _searchDebounceTimer?.cancel();
    if (keyword.trim().isEmpty) {
      searchResults.clear();
      isSearching.value = false;
      searchError.value = '';
      return;
    }
    // 复核2-P2：防抖窗口期同步置搜索中——否则 300ms 内显示假「未找到相关消息」
    isSearching.value = true;
    _searchDebounceTimer = Timer(const Duration(milliseconds: 300), () async {
      searchError.value = '';
      try {
        final chatId = conversation.chatId;
        if (chatId == null || chatId.isEmpty) return;

        final result = await UserApi.searchMessagesInChat(
          chatId: chatId,
          keyword: keyword,
          page: 1,
          size: 50,
        );

        // CH7W-020：请求失败（null）给出错误态，不再静默清空
        if (result == null) {
          searchResults.clear();
          searchError.value = '搜索失败，请重试'.tr;
          return;
        }

        final chatMessages = parseSearchResult(result);
        if (chatMessages.isNotEmpty) {
          searchResults.assignAll(chatMessages);
          info('✅ 搜索到 ${chatMessages.length} 条消息');
        } else {
          searchResults.clear();
        }
      } catch (e, s) {
        error('❌ 搜索消息失败: $e', s);
        searchResults.clear();
        searchError.value = '搜索失败，请重试'.tr;
      } finally {
        isSearching.value = false;
      }
    });
  }

  /// 解析服务端会话内搜索结果（REQ-FIX-001 §4 / B-1）
  List<ChatMessage> parseSearchResult(Map<String, dynamic>? result) {
    if (result == null) return const [];
    final messages = result['messages'] as List<dynamic>? ?? const [];
    final chatMessages = <ChatMessage>[];
    for (final msgData in messages) {
      final msg = _convertServerMessageToChatMessage(
        msgData as Map<String, dynamic>,
      );
      if (msg != null) chatMessages.add(msg);
    }
    chatMessages.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return chatMessages;
  }

  /// 跳转到指定消息并高亮。
  ///
  /// fix-client-ui-quality P0：拆帧执行，根治点击搜索结果触发 `_owner != null`。
  /// 原实现同一帧内同步写 isSearchMode/searchResults/searchKeyword + 启动滚动动画
  /// + 清高亮 Future.delayed，叠加 SearchOverlay 卸载的 rebuild，在 Element
  /// reconcile 中命中已 detach 的 RenderObject。现改为：先关搜索（下帧卸载
  /// overlay）→ PostFrameCallback 里滚动（等布局稳定）→ 高亮清除改 Timer 由
  /// onClose 统一取消。
  /// 以目标消息为锚向服务端拉前后各一页合并进列表（jumpToMessage 兜底）。
  ///
  /// 服务端锚点分页（ChatHistoryController 契约）按 msgCreateTime+msgId 复合
  /// 游标严格排除锚点本身：reverse=true 拉更旧、false 拉更新。收藏跳转携带
  /// [anchorMessage]（收藏记录副本）补齐锚点，保证目标消息能进列表被定位。
  Future<void> _fetchAroundTargetAndMerge(
    String msgId, {
    ChatMessage? anchorMessage,
  }) async {
    final chatId = _getChatId();
    _anchorFetchFailed = false;
    try {
      final older = isGroupChat
          ? await _imSdkManager.fetchGroupHistory(
              chatId: chatId,
              lastMsgId: msgId,
              pageSize: 50,
              includeAnchor: true,
            )
          : await _imSdkManager.fetchC2CHistory(
              chatId: chatId,
              lastMsgId: msgId,
              pageSize: 50,
              // 单聊与群聊同构：锚点本体由 older 页 includeAnchor 带回
              includeAnchor: true,
            );
      final newer = isGroupChat
          ? await _imSdkManager.fetchGroupHistory(
              chatId: chatId,
              lastMsgId: msgId,
              pageSize: 50,
              reverse: false,
              // 目标消息本体由 older 页的 includeAnchor 带回（锚点=更旧页的「最新」
              // 邻居语义上属于这里；newer 页不再重复请求锚点）
              includeAnchor: false,
            )
          : await _imSdkManager.fetchC2CHistory(
              chatId: chatId,
              lastMsgId: msgId,
              pageSize: 50,
              reverse: false,
              includeAnchor: false,
            );
      final incoming = <ChatMessage>[
        if (anchorMessage != null) anchorMessage,
        ...older,
        ...newer,
      ];
      if (incoming.isNotEmpty) {
        info(
          '[Chat] 🎯 锚点拉取合并: older=${older.length}, newer=${newer.length}, '
          'anchor=${anchorMessage != null}',
        );
        _mergeMessagesIntoCurrentList(incoming);
        // 登记保护行：后续 replace:true 重载重新并入，防锚点被冲掉（根因4）
        _jumpAnchorMessage = anchorMessage;
      } else {
        info('[Chat] 🎯 锚点拉取为空（消息可能已删除）: msgId=$msgId');
      }
    } catch (e, s) {
      _anchorFetchFailed = true;
      error('❌ 锚点拉取历史消息失败: $e', s);
    }
  }

  Future<void> jumpToMessage(String msgId, {ChatMessage? anchorMessage}) async {
    // 搜索结果即本会话消息（服务端全量检索）：先存副本，供本地未命中时直接并入列表
    final searchSnapshot = List<ChatMessage>.from(searchResults);
    // 关闭搜索覆盖层（触发外层 Obx 在下一帧卸载 SearchOverlay）
    isSearchMode.value = false;
    searchResults.clear();
    searchKeyword.value = '';

    info(
      '[Chat] 🎯 jump 入口: msgId=$msgId, anchor=${anchorMessage != null}, '
      '本地消息数=${messages.length}, 搜索快照=${searchSnapshot.length}',
    );
    // 在本地已加载消息中查找（searchResults 是服务端全量，messages 是本地子集）
    int index = messages.indexWhere(
      (m) => m.msgId == msgId || m.clientMsgId == msgId,
    );
    info('[Chat] 🎯 本地查找: index=$index');

    // 本地未命中：搜索结果消息直接并入当前列表（本群消息都能定位，无需翻历史）
    if (index == -1) {
      if (searchSnapshot.isNotEmpty) {
        info('[Chat] 🎯 本地未命中，并入搜索快照 ${searchSnapshot.length} 条');
        _mergeMessagesIntoCurrentList(searchSnapshot);
        index = messages.indexWhere(
          (m) => m.msgId == msgId || m.clientMsgId == msgId,
        );
        info('[Chat] 🎯 快照合并后查找: index=$index');
      }
    }
    // 兜底：仍找不到时走「服务端锚点拉取」——以目标 msgId 为锚，向服务端
    // 拉锚点前一页（reverse=true，更旧）+ 后一页（reverse=false，更新）合并进
    // 列表。服务端锚点分页不含锚点消息本身，收藏跳转路径由
    // conversation.jumpToMessageRecord 携带目标消息副本补齐。
    // （原实现循环 loadMoreHistoryMessages 最多翻 20 页，老消息找不到就
    // 静默放弃，收藏跳转「有时不居中」根因。）
    if (index == -1) {
      info('[Chat] 🎯 快照仍未命中，走锚点拉取');
      await _fetchAroundTargetAndMerge(msgId, anchorMessage: anchorMessage);
      index = messages.indexWhere(
        (m) => m.msgId == msgId || m.clientMsgId == msgId,
      );
      info('[Chat] 🎯 锚点合并后查找: index=$index, fetchFailed=$_anchorFetchFailed');
    }

    if (index == -1) {
      // 根因5：网络失败 ≠ 消息删除，文案区分，避免误导用户
      Get.snackbar(
        '提示'.tr,
        jumpFailureMessage(fetchFailed: _anchorFetchFailed),
        duration: const Duration(seconds: 1),
      );
      _jumpAnchorMessage = null;
      return;
    }

    // 高亮目标消息（ChatMessageListBody 的 ever() Worker 负责 setState）
    highlightedMsgId.value = msgId;

    // 拆帧滚动：等搜索 overlay 卸载、消息列表布局稳定后再 animateTo，
    // 先按估算高度滚到目标附近，再用 Scrollable.ensureVisible 精确居中。
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (isClosed || !scrollController.hasClients) {
        _scheduleHighlightClear();
        return;
      }
      // 根因3：闭包内用 jumpId 重查 index——异步期间（锚点拉取 await）messages
      // 可能被合并/重排（新消息到达/离线重载），闭包捕获的 index 已漂移。
      final jumpIndex = messages.indexWhere(
        (m) => m.msgId == msgId || m.clientMsgId == msgId,
      );
      if (jumpIndex == -1) {
        _scheduleHighlightClear();
        return;
      }
      // reverse ListView 视觉序：0=底部（最新），时间序 index 需反转
      final targetVisualIndex = messages.length - 1 - jumpIndex;
      // 初估升级：底部一屏消息通常已 build，直接用实测锚点拟合真实行高，
      // 比固定 80px 准一个量级（图片会话实测可达 300px+/条）；无锚点再退固定值
      final initialMeasured = _measureBuiltAnchorOffsets();
      var targetOffset = initialMeasured.length >= 2
          ? refineTargetOffset(
              targetVisualIndex: targetVisualIndex,
              measuredOffsets: initialMeasured,
              maxScrollExtent: scrollController.position.maxScrollExtent,
              fallbackItemHeight: _kEstimatedMessageItemHeight,
            )
          : estimateReverseOffset(
              index: jumpIndex,
              maxScrollExtent: scrollController.position.maxScrollExtent,
              itemHeight: _kEstimatedMessageItemHeight,
            );
      info(
        '[Chat] 🎯 postFrame: jumpIndex=$jumpIndex, '
        'targetVisualIndex=$targetVisualIndex, 初估锚点=${initialMeasured.length}个, '
        'offset=$targetOffset, '
        'maxScroll=${scrollController.position.maxScrollExtent}',
      );

      // 迭代逼近（真机实锤根因6）：固定行高 80px 在图片/长文会话严重失准，
      // 且 maxScrollExtent 是 lazy 估算值、滚动中会变——首轮估算可能差出
      // 视口外数屏，目标永远不被 build。每轮未命中就用「已 build 消息的
      // 实测 offset」拟合真实行高重估，最多 _kJumpMaxRounds 轮收敛。
      BuildContext? locatedCtx;
      for (var round = 0; round < _kJumpMaxRounds; round++) {
        final cap = scrollController.position.maxScrollExtent;
        await scrollController.animateTo(
          targetOffset.clamp(0.0, cap),
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
        if (isClosed) {
          _scheduleHighlightClear();
          return;
        }
        // 动画窗口内 messages 可能被合并/重排：每轮重查 key
        final liveIndex = messages.indexWhere(
          (m) => m.msgId == msgId || m.clientMsgId == msgId,
        );
        if (liveIndex == -1) {
          _scheduleHighlightClear();
          return;
        }
        final key =
            messageAnchorKeys[MessageMerger.mergeKey(messages[liveIndex])];
        final located = await waitUntil(
          test: () => key?.currentContext != null,
          timeout: const Duration(milliseconds: 700),
        );
        if (isClosed) return;
        if (located && key?.currentContext != null) {
          locatedCtx = key!.currentContext;
          info('[Chat] 🎯 第${round + 1}轮命中: msgId=$msgId');
          break;
        }
        // 未命中：实测已 build 锚点，线性拟合重估目标 offset
        final measured = _measureBuiltAnchorOffsets();
        targetOffset = refineTargetOffset(
          targetVisualIndex: messages.length - 1 - liveIndex,
          measuredOffsets: measured,
          maxScrollExtent: scrollController.position.maxScrollExtent,
          fallbackItemHeight: _kEstimatedMessageItemHeight,
        );
        info(
          '[Chat] 🎯 第${round + 1}轮未命中：实测锚点=${measured.length}个, '
          '重估 offset=$targetOffset, '
          'maxScroll=${scrollController.position.maxScrollExtent}',
        );
      }
      if (isClosed) return;
      _jumpAnchorMessage = null; // 保护行使命完成（滚动窗口已过）
      final visibleCtx = locatedCtx;
      if (visibleCtx == null) {
        // 最后兜底：逐屏向目标方向跳跃（jumpTo 无动画），直到目标被 build
        // 或到列表尽头（拟合在极端高度分布下仍可能差几屏，逐屏扫描保底命中）
        final viewport = scrollController.position.viewportDimension;
        var probe = scrollController.offset;
        final maxScroll = scrollController.position.maxScrollExtent;
        while (probe < maxScroll &&
            scrollController.offset < maxScroll &&
            !(isClosed)) {
          probe = (probe + viewport).clamp(0.0, maxScroll);
          scrollController.jumpTo(probe);
          await Future<void>.delayed(const Duration(milliseconds: 60));
          if (isClosed) return;
          final liveIndex = messages.indexWhere(
            (m) => m.msgId == msgId || m.clientMsgId == msgId,
          );
          if (liveIndex == -1) break;
          final key =
              messageAnchorKeys[MessageMerger.mergeKey(messages[liveIndex])];
          if (key?.currentContext != null) {
            locatedCtx = key!.currentContext;
            info('[Chat] 🎯 逐屏跳跃兜底命中: msgId=$msgId, offset=$probe');
            break;
          }
        }
      }
      final finalCtx = locatedCtx;
      if (finalCtx == null) {
        // 全部兜底失败：停在最后位置，保留高亮
        info('[Chat] 🎯 迭代逼近超时未 build，保留重估位置: msgId=$msgId');
        _scheduleHighlightClear();
        return;
      }
      Scrollable.ensureVisible(
        finalCtx,
        alignment: 0.5,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
      // 滚动成功后再启动高亮 3s 计时（定位失败时保留高亮，避免「高亮在但看不见」）
      _scheduleHighlightClear();
    });
  }

  /// 实测已 build 消息锚点的滚动 offset（视觉序 → offset，0=底部）。
  /// 供跳转定位迭代逼近拟合真实行高（图片/长文会话 80px 估算严重失准）。
  Map<int, double> _measureBuiltAnchorOffsets() {
    final measured = <int, double>{};
    for (var i = 0; i < messages.length; i++) {
      final key = messageAnchorKeys[MessageMerger.mergeKey(messages[i])];
      final ro = key?.currentContext?.findRenderObject();
      if (ro == null) continue;
      try {
        final viewport = RenderAbstractViewport.of(ro);
        measured[messages.length - 1 - i] = viewport
            .getOffsetToReveal(ro, 0)
            .offset;
      } catch (_) {
        // 布局中的 renderObject 测量失败就跳过，用其余锚点拟合
      }
    }
    return measured;
  }

  /// 3 秒后清除高亮：改 Timer 由 onClose 取消，避免泄漏 + dispose 后异步写入。
  void _scheduleHighlightClear() {
    _highlightClearTimer?.cancel();
    // 6s：跳转+锚点拉取后用户需要扫视定位，3s 常常还没看到就消失（E-UX 实测）
    _highlightClearTimer = Timer(const Duration(seconds: 6), () {
      if (!isClosed) highlightedMsgId.value = '';
    });
  }

  /// 检查本地消息记录，如果为空则从服务器同步
  Future<void> _checkAndSyncMessages() async {
    try {
      // 如果本地已有消息记录，则不需要同步
      if (messages.isNotEmpty) {
        info('ℹ️ 本地已有 ${messages.length} 条消息，无需同步');
        return;
      }

      info('🔍 本地无消息记录，开始从服务器同步');
      await syncMessagesFromServer();
    } catch (e, s) {
      error('❌ 检查和同步消息失败: $e', s);
    }
  }

  /// 从服务器同步聊天记录（当本地没有消息记录时）
  ///
  /// 走 SDK 的 fetchC2CHistory/fetchGroupHistory，消息自动存入本地 DB
  Future<void> syncMessagesFromServer() async {
    try {
      final chatId = conversation.chatId ?? _getChatId();
      info('🔄 开始同步服务器消息，chatId: $chatId');

      if (isGroupChat) {
        final serverMessages = await _imSdkManager.fetchGroupHistory(
          chatId: chatId,
          pageSize: 50,
        );
        if (serverMessages.isNotEmpty) {
          serverMessages.sort((a, b) => a.timestamp.compareTo(b.timestamp));
          _mergeMessagesIntoCurrentList(
            serverMessages,
            replace: messages.isEmpty,
          );
          info('✅ 成功同步 ${serverMessages.length} 条群聊消息');
        }
        return;
      }

      final serverMessages = await _imSdkManager.fetchC2CHistory(
        chatId: chatId,
        pageSize: 50,
      );
      if (serverMessages.isNotEmpty) {
        serverMessages.sort((a, b) => a.timestamp.compareTo(b.timestamp));
        _mergeMessagesIntoCurrentList(
          serverMessages,
          replace: messages.isEmpty,
        );
        info('✅ 成功同步 ${serverMessages.length} 条消息');
      } else {
        info('ℹ️ 服务器没有返回消息记录');
      }
    } catch (e, s) {
      error('❌ 同步服务器消息失败: $e', s);
    }
  }

  /// 将服务器消息数据转换为ChatMessage对象
  ChatMessage? _convertServerMessageToChatMessage(
    Map<String, dynamic> msgData,
  ) {
    try {
      final msgId = msgData['msgId']?.toString() ?? '';
      return ChatMessage(
        clientMsgId: '',
        msgId: msgId,
        fromUserId: msgData['fromUserId']?.toString() ?? '',
        toUserId: msgData['toUserId']?.toString() ?? '',
        content: msgData['msgContent']?.toString() ?? '',
        timestamp: DateTime.fromMillisecondsSinceEpoch(
          msgData['msgCreateTime'] as int? ?? 0,
        ),
        type: msgData['msgFormat'] as int? ?? 1,
        status: _convertMsgStatusToMessageStatus(
          msgData['msgStatus'] as int? ?? 1,
        ),
        chatId: msgData['chatId']?.toString() ?? '',
      );
    } catch (e, s) {
      error('❌ 转换服务器消息失败: $e, 消息数据: $msgData', s);
      return null;
    }
  }

  /// 将服务器的msgFormat转换为MessageType
  MessageType _convertMsgFormatToMessageType(int msgFormat) {
    return MessageType.fromCode(msgFormat);
  }

  /// 将服务器的msgStatus转换为MessageStatus
  MessageStatus _convertMsgStatusToMessageStatus(int msgStatus) {
    // 含 case 5(撤回)的整型映射抽到 mapServerMsgStatus，便于单测覆盖
    return mapServerMsgStatus(msgStatus);
  }

  // ==================== 消息撤回 ====================

  /// 撤回消息
  ///
  /// 治本(spec-002)：群撤回改成"撤回状态机"——发包后不立即本地标撤回、不立即弹
  /// "已撤回"，进入"撤回中"瞬态(阻断重复点击)；终态由服务端广播(成功)、拒绝回调
  /// (失败)或 5s 超时三者驱动。单聊撤回不在本规格范围，维持原 fire-and-forget 行为。
  Future<void> withdrawMessage(ChatMessage message) async {
    try {
      info('🔙 开始撤回消息: ${message.msgId}');

      if (isGroupChat) {
        _withdrawGroupMessage(message);
      } else {
        _imSdkManager.withdrawMessage(
          message.msgId,
          message.fromUserId,
          message.toUserId,
        );
        // 单聊：维持原 fire-and-forget（spec-002 不涉及单聊撤回）
        _applyLocalWithdrawSuccess(message);
      }
    } catch (e, s) {
      error('❌ 撤回消息失败: $e', s);
      Get.snackbar('撤回失败'.tr, '撤回消息时出现异常'.tr, snackPosition: SnackPosition.TOP);
    }
  }

  /// 群撤回状态机入口
  void _withdrawGroupMessage(ChatMessage message) {
    final msgId = message.msgId;

    // msgId 空 → 服务端 msgId 尚未回填，撤回必然失败(msgId=0 被服务端拒)，前置拦截
    if (msgId.isEmpty) {
      info('⚠️ 群撤回取消：msgId 为空(服务端 msgId 尚未回填)');
      Get.snackbar('撤回失败'.tr, '消息正在发送中，请稍后重试'.tr, snackPosition: SnackPosition.TOP);
      return;
    }

    // 阻断重复点击/并发撤回：任一在途即全阻断(真单飞)。
    // _pendingGroupWithdrawMsgId 是 SDK 单字段——若允许不同消息并发撤回，后撤的会
    // 覆盖前撤的 pending，前撤失败响应到达时会被错配到后撤那条(误报失败+回滚)。
    if (_withdrawingGroupMsgIds.isNotEmpty) {
      info('⚠️ 群撤回取消：已有撤回在途(msgIds=$_withdrawingGroupMsgIds)');
      return;
    }

    // 进入"撤回中"瞬态 + 起 5s 超时保护
    _withdrawingGroupMsgIds.add(msgId);
    _groupWithdrawTimers[msgId] = Timer(
      const Duration(seconds: 5),
      () => _handleGroupWithdrawTimeout(msgId),
    );

    // 即时反馈（避免用户在等广播返回的空档以为没响应）
    Get.snackbar(
      '撤回中'.tr,
      '正在撤回消息...'.tr,
      snackPosition: SnackPosition.TOP,
      duration: const Duration(seconds: 1),
    );

    // 发包（socket 层仍 fire-and-forget；成败经 listener 回传）
    _imSdkManager.withdrawGroupMessage(_getChatId(), msgId);
  }

  /// 群撤回失败回调：回滚"撤回中"态 + 提示
  /// 成功经广播 push → onMessageStatusChanged(withdraw) 处理，这里只兜失败。
  void _handleGroupWithdrawResult(String msgId, bool success, String reason) {
    if (success) return;
    if (!_withdrawingGroupMsgIds.remove(msgId)) return;
    _groupWithdrawTimers[msgId]?.cancel();
    _groupWithdrawTimers.remove(msgId);
    info('❌ 群撤回失败: msgId=$msgId, reason=$reason');
    Get.snackbar('撤回失败'.tr, '服务端拒绝撤回，请重试'.tr, snackPosition: SnackPosition.TOP);
  }

  /// 群撤回超时：5s 未收到成功广播或失败响应 → 放弃等待(中性提示，不当失败)
  /// 提示中性化是因为广播可能只是迟到——若当失败提示，而第 6s 广播到达(from==self)
  /// 又把消息置撤回态，用户会先看"超时失败"转眼消息变撤回，语义割裂。
  /// 集合照常 remove(放弃等待)，迟到广播照常经 status 监听改状态，语义自洽。
  void _handleGroupWithdrawTimeout(String msgId) {
    if (!_withdrawingGroupMsgIds.remove(msgId)) return;
    _groupWithdrawTimers.remove(msgId);
    info('⏰ 群撤回 5s 未收到结果，放弃等待(广播可能迟到): msgId=$msgId');
    Get.snackbar('提示'.tr, '撤回请求已发送，结果稍后确认'.tr, snackPosition: SnackPosition.TOP);
  }

  /// 本地置撤回成功（单聊 fire-and-forget 路径复用）
  void _applyLocalWithdrawSuccess(ChatMessage message) {
    final index = messages.indexWhere(
      (m) => m.msgId == message.msgId || m.clientMsgId == message.clientMsgId,
    );
    if (index != -1) {
      messages[index] = message.copyWith(
        type: MessageType.recall.code,
        status: MessageStatus.withdraw,
        withdrawStatus: MessageWithdrawStatus.yes,
      );
      info('✅ 消息已撤回: ${message.msgId}');
      Get.snackbar(
        '提示'.tr,
        '消息已撤回'.tr,
        snackPosition: SnackPosition.TOP,
        duration: const Duration(seconds: 1),
      );
    }
  }

  /// 检查消息是否可撤回（2分钟内自己发送的消息，且当前无撤回在途）。
  /// 判定逻辑抽到 WithdrawPolicy（纯函数，便于单测），见
  /// lib/screens/chat/utils/withdraw_policy.dart
  bool canWithdrawMessage(ChatMessage message) {
    return WithdrawPolicy.canWithdraw(
      message: message,
      myUserId: _appData.user.value.id,
      inFlightGroupWithdrawIds: _withdrawingGroupMsgIds,
      isGroupChat: isGroupChat,
      isGroupOwner: isGroupOwner.value,
      isGroupAdmin: isGroupAdmin.value,
    );
  }

  // ==================== 表情回应 / 群公告 / 聊天设置（ch7d 照稿） ====================

  /// 本地移除单条消息（照稿消息操作 del：msg.remove()，仅展示层，
  /// 不调服务端；重进会话仍可从历史拉回）
  void removeLocalMessage(ChatMessage message) {
    final key = MessageMerger.mergeKey(message);
    messages.removeWhere((m) => MessageMerger.mergeKey(m) == key);
    messageAnchorKeys.remove(key);
  }

  /// 添加表情回应（仅本地闭环，照稿 wireBubbles reaction）。
  /// key 双 id 均空时不落（发送前的本地消息不可稳定标识）。
  void addMessageReaction(ChatMessage message, String emoji) {
    final key = ReactionStore.key(message.msgId, message.clientMsgId);
    if (key == null) return;
    messageReactions[key] = emoji;
  }

  /// 读取消息的本地表情回应（无则 null）
  String? reactionOf(ChatMessage message) {
    final key = ReactionStore.key(message.msgId, message.clientMsgId);
    return key == null ? null : messageReactions[key];
  }

  /// 拉取群公告（照稿 .notice 公告条数据源；失败/为空静默）
  Future<void> _loadGroupNotice() async {
    final groupId = conversation.groupId;
    if (groupId == null || groupId.isEmpty) return;
    try {
      final info = await UserApi.getGroupInfo(groupId: groupId);
      final notice = info?['notice']?.toString().trim() ?? '';
      groupNotice.value = notice;
    } catch (e) {
      debug('群公告拉取失败（公告条不展示）: $e');
    }
  }

  /// 切换聊天置顶（照稿聊天设置 sheet；本地即时 + SDK 持久化）。
  ///
  /// 返回是否真的生效（PP-092）：搜索/收藏等入口手拼的会话 chatId 是**空串**，
  /// 原先只判 `== null` → 本地态照翻、SDK 拿到空串什么也没存，
  /// 视图却无条件弹「已置顶」= 假成功。
  bool toggleChatPin() {
    final chatId = conversation.chatId;
    if (chatId == null || chatId.isEmpty) return false;
    isChatPinned.value = !isChatPinned.value;
    _imSdkManager.pinConversation(chatId, isChatPinned.value);
    _syncConversationSettings();
    return true;
  }

  /// 切换消息免打扰（同上，返回值语义同 [toggleChatPin]）
  bool toggleChatMute() {
    final chatId = conversation.chatId;
    if (chatId == null || chatId.isEmpty) return false;
    isChatMuted.value = !isChatMuted.value;
    _imSdkManager.muteConversation(chatId, isChatMuted.value);
    _syncConversationSettings();
    return true;
  }

  /// 置顶/免打扰变更同步回会话列表（弹窗判定与置顶排序读同一份数据）
  void _syncConversationSettings() {
    if (Get.isRegistered<ConversationLogic>()) {
      Get.find<ConversationLogic>().applyLocalConversationSettings(
        conversation.chatId ?? '',
        isMuted: isChatMuted.value,
        isPinned: isChatPinned.value,
      );
    }
  }

  /// 清空聊天记录（走查 7 轮：真清空，仅清自己视角）。
  /// 三层：内存列表 + SDK 本地 DB（clearChatHistory）+ 服务端漫游水位
  /// （PUT /api/conversation/settings/clear，历史查询按水位过滤）。
  /// 服务端失败不回滚（本地已清；下次设置时可再清）。
  /// 清空当前会话聊天记录。
  ///
  /// PP-072：返回**服务端是否清理成功**，供调用方按真实结果反馈。
  /// 原先返回 void，聊天页视图**不 await 就弹**「聊天记录已清空」——
  /// 服务端失败时会先后出现「已清空」与「云端清理失败」两条矛盾提示。
  /// （群信息页入口 `group_info_logic.clearChatRecords` 已是返回 bool 的正确形态。）
  Future<bool> clearChatRecords() async {
    messages.clear();
    messageAnchorKeys.clear();
    // review P1：清空后同步会话列表摘要（否则列表仍显示旧最后一条消息）
    final now = DateTime.now();
    AppEvent.onConversationUpdated.add(
      conversation.copyWith(
        lastMessage: '聊天记录已清空'.tr,
        timestamp: now.toString().substring(11, 16),
        lastMsgFormat: 1,
        unreadCount: 0,
      ),
    );
    final chatId = conversation.chatId;
    if (chatId == null || chatId.isEmpty) {
      // 没有 chatId 就清不了服务端水位（搜索/收藏等入口进来的会话）——
      // PP-072：明确告知，不静默按成功处理
      info('🧹 会话无 chatId，仅清空本机消息，未清服务端水位');
      OkToast.showToast('本机已清空；云端记录清理失败，稍后可重试'.tr, err: true);
      return false;
    }

    // 本地 DB + 服务端漫游水位（独立实现，群信息页共用，见 clearChatRecordsStandalone）
    final serverOk = await clearChatRecordsStandalone(chatId);
    if (!serverOk) {
      OkToast.showToast('本机已清空；云端记录清理失败，稍后可重试'.tr, err: true);
    }
    info('🧹 已清空当前会话聊天记录（本地 DB + 服务端水位），serverOk=$serverOk');
    return serverOk;
  }

  // ==================== 草稿保存 ====================

  /// 保存/删除草稿
  void _saveDraft() {
    final text = textController.text.trim();
    final chatId = conversation.chatId;
    if (chatId == null) return;
    // 调用SDK保存草稿（非空保存，空则删除）
    _imSdkManager.onUserLeaveChat(chatId, text);
    info('📝 草稿保存: "$text"');
  }

  // ==================== @成员处理 ====================

  /// 插入@成员到输入框
  /// 走查9轮：只替换「@」起头的占位，保留光标前后文本（原实现整串重建丢光标后内容）
  void insertAtMember(String userId, String nickname) {
    final text = textController.text;
    final selStart = textController.selection.start;
    final selEnd = textController.selection.end;

    String beforeAt;
    String afterAt = '';
    if (selStart >= 0) {
      final textBeforeCursor = text.substring(0, selStart);
      final lastAtIndex = textBeforeCursor.lastIndexOf('@');
      if (lastAtIndex != -1) {
        // 只替换 @ 到光标之间的占位（通常为「@」或「@小」），光标后原样保留
        beforeAt = textBeforeCursor.substring(0, lastAtIndex);
      } else {
        beforeAt = textBeforeCursor;
      }
      afterAt = text.substring(selEnd >= 0 ? selEnd : selStart);
    } else {
      beforeAt = text;
    }

    final newText = '$beforeAt@$nickname $afterAt';
    textController.text = newText;
    final cursor = newText.length - afterAt.length;
    textController.selection = TextSelection.collapsed(offset: cursor);

    // @多人：Map 后选覆盖先选（只上报最后一人）——改按 key 保留多人
    atMembers[userId] = nickname;
    showMemberSelector.value = false;
  }

  /// 解析文本中被@的userId列表
  List<String> parseAtUserIds() {
    // 从atMembers中提取所有被@的userId
    return atMembers.keys.toList();
  }

  /// CH7W-023：手动删除文本中的「@昵称」占位后，同步移除 atMembers 中
  /// 已不存在的条目（此前 atMembers 仅在发送后清，删除 @ 后下一条消息
  /// 仍携带旧 @）。
  void syncAtMembersWithText(String text) {
    final staleIds = atMembers.entries
        .where((e) => !text.contains('@${e.value}'))
        .map((e) => e.key)
        .toList();
    for (final id in staleIds) {
      atMembers.remove(id);
    }
  }

  @override
  void onClose() {
    StickerScope.unbind(_getChatId());
    _groupReadRefreshTimer?.cancel();
    // ✅ 保存草稿
    _saveDraft();

    // ✅ 退出时清零SQLite未读数（SDK收到消息时总是incrementUnread:true，不管会话是否打开）
    final chatId = _getChatId();
    if (chatId.isNotEmpty) {
      _clearUnreadOnExit(chatId);
    }

    // ✅ 清空当前打开的会话ID（Flutter层）
    AppEvent.currentOpenChatId.add('');
    info("🔒 清空当前打开会话（Flutter层）");

    // ✅ 关闭会话管理器（自动清空SDK会话ID）
    _sessionManager?.close();
    _sessionManager = null;

    textController.dispose();
    scrollController.dispose();

    // 清理键盘观察者
    if (_keyboardObserver != null) {
      WidgetsBinding.instance.removeObserver(_keyboardObserver!);
    }

    // 清理事件订阅
    _messageStatusSubscription?.cancel();
    _newMessageSubscription?.cancel();
    _typingStatusSubscription?.cancel();
    _readReceiptSubscription?.cancel();
    _offlineSyncSubscription?.cancel();
    _mediaDownloadSubscription?.cancel();
    _groupWithdrawResultSubscription?.cancel();

    // 清理Timer
    _typingNotifyTimer?.cancel();
    _typingClearTimer?.cancel();
    _searchDebounceTimer?.cancel();
    _highlightClearTimer?.cancel();
    // 群撤回状态机：清理挂起的超时定时器
    for (final timer in _groupWithdrawTimers.values) {
      timer.cancel();
    }
    _groupWithdrawTimers.clear();
    _withdrawingGroupMsgIds.clear();

    super.onClose();
  }

  /// 退出会话时清零未读数
  /// SDK内部_handlePushMsg收到消息时总是incrementUnread:true更新SQLite，
  /// 即使当前会话已打开。所以退出时需要清零SQLite未读数，否则导航页badge不准。
  Future<void> _clearUnreadOnExit(String chatId) async {
    try {
      await _imSdkManager.updateConversationUnreadCount(chatId, 0);
      final conversationLogic = Get.find<ConversationLogic>();
      conversationLogic.clearUnreadCount(chatId);
      final cleared = conversationLogic.conversationList.firstWhere(
        (c) => c.chatId == chatId,
        orElse: () => Conversation(
          name: '',
          headImage: '',
          lastMessage: '',
          timestamp: '',
          userId: '',
          chatId: chatId,
          unreadCount: 0,
        ),
      );
      AppEvent.onConversationUpdated.add(cleared.copyWith(unreadCount: 0));
    } catch (e, s) {
      info("⚠️ 退出会话时清零未读数失败: $e");
    }
  }

  // ==================== 音视频通话 ====================

  /// 发起通话
  Future<void> initiateCall({required int mediaType}) async {
    try {
      final currentUserId = _appData.user.value.id;
      final targetUserId = conversation.targetUserId ?? '';
      if (targetUserId.isEmpty) {
        Get.snackbar('提示'.tr, '无法获取对方信息'.tr);
        return;
      }

      // 复核1-P1：拉黑好友禁止发起通话（资料页按钮已禁，会话页入口旁路
      // 拦截——与「发消息」按钮的拉黑语义一致）
      if (await _isTargetBlocked(targetUserId)) {
        OkToast.showToast('已拉黑，无法通话'.tr, err: true);
        return;
      }

      // 0. 检查权限
      final hasPermission = await _checkCallPermissions(mediaType);
      if (!hasPermission) return;

      // 1. 创建通话会话
      final session = await CallService.initiateCall(targetUserId, mediaType);

      // 1.5 校验 callId 合法（消除第二处归零：非法 callId 不跳转，spec Req1）
      final sessionIdInt = int.tryParse(session.callId);
      if (sessionIdInt == null || sessionIdInt == 0) {
        Get.snackbar('通话失败'.tr, '会话标识异常，请重试'.tr);
        return;
      }

      // 2. 获取 LiveKit token
      final tokenResp = await CallService.getToken(
        session.roomName!,
        currentUserId,
      );

      // 3. 发送通话信令
      IMSDKManager.to.sendCallOffer(
        sessionId: session.callId,
        fromUserId: currentUserId,
        toUserId: targetUserId,
        callType: mediaType,
        roomName: session.roomName!,
        fromUserName: _appData.user.value.userName,
        fromUserAvatar: _appData.user.value.avatar ?? '',
      );

      // 4. 跳转到通话页面（await 通话结束返回）
      await Get.toNamed(
        RouterName.videoCall,
        arguments: {
          'wsUrl': tokenResp.wsUrl,
          'token': tokenResp.token,
          'roomName': tokenResp.roomName,
          'remoteUserId': targetUserId,
          'remoteUserName': conversation.targetUserName ?? targetUserId,
          // ch7w CH7W-015：携带对端头像，通话页头像渲染用
          'remoteAvatar': conversation.targetUserAvatar ?? '',
          'isCaller': true,
          'mediaType': mediaType,
          'sessionId': sessionIdInt, // 已校验非零（见 1.5），不再 ?? 0
        },
      );
      // feat-call-c2c-experience-04：通话终态消息由服务端程序化落库（单写 caller→callee），
      // 主叫侧无推送，挂断回到 chat 页时增量拉取，把落库的 CALL_MSG 合并进当前列表实时显示。
      await _loadHistoryMessages();
      _scrollToBottom();
    } catch (e, s) {
      error('[Chat] 发起通话失败: $e', s);
      Get.snackbar('通话失败'.tr, '无法发起通话: @e'.trParams({'e': e.toString()}));
    }
  }

  /// 打开群通话成员选择弹层（feat-call-group）
  ///
  /// 复用 _loadGroupMembers 已缓存的 groupMemberNames/groupMemberAvatars，
  /// 默认全选（不含自己），确认后发起群通话。
  Future<void> showGroupCallMemberPicker({required int mediaType}) async {
    final currentUserId = _appData.user.value.id;
    final inviteeEntries = groupMemberNames.entries
        .where((e) => e.key != currentUserId)
        .toList();
    if (inviteeEntries.isEmpty) {
      Get.snackbar('提示'.tr, '群成员尚未加载完成，请稍后再试'.tr);
      return;
    }

    final selected = await Get.bottomSheet<List<String>>(
      GroupCallMemberSheet(
        mediaType: mediaType,
        memberNames: {for (final e in inviteeEntries) e.key: e.value},
        memberAvatars: {
          for (final e in inviteeEntries)
            if (groupMemberAvatars[e.key] != null)
              e.key: groupMemberAvatars[e.key]!,
        },
      ),
      isScrollControlled: true,
      ignoreSafeArea: false,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
    );
    if (selected == null || selected.isEmpty) return;

    await initiateGroupCall(mediaType: mediaType, memberIds: selected);
  }

  /// 发起群通话（feat-call-group）
  ///
  /// 群通话上行全走 REST：不发 sendCallOffer，170 INVITE 由服务端 im-business 广播。
  /// [memberIds] 被邀请成员（不含自己）；缺省时兜底邀请全群其他成员。
  Future<void> initiateGroupCall({
    required int mediaType,
    List<String>? memberIds,
  }) async {
    try {
      final groupId = conversation.groupId;
      if (groupId == null || groupId.isEmpty) {
        Get.snackbar('提示'.tr, '无法获取群信息'.tr);
        return;
      }
      final currentUserId = _appData.user.value.id;

      // 0. 被邀请集合：选人结果，或默认全群其他成员
      final inviteeIds = (memberIds ?? groupMemberNames.keys.toList())
          .where((id) => id != currentUserId)
          .toList();

      // 0.5 前置人数校验（服务端 D8 也校验，双保险）
      final validateError = GroupCallPolicy.validateInviteeCount(
        inviteeCount: inviteeIds.length,
        mediaType: mediaType,
      );
      if (validateError != null) {
        Get.snackbar('无法发起'.tr, validateError);
        return;
      }

      // 1. 检查权限
      final hasPermission = await _checkCallPermissions(mediaType);
      if (!hasPermission) return;

      // 2. 创建群通话会话
      final session = await CallService.initiateGroupCall(
        groupId,
        inviteeIds,
        mediaType,
      );

      // 2.5 校验 callId 合法（对齐单聊防归零）
      final sessionIdInt = int.tryParse(session.callId);
      if (sessionIdInt == null || sessionIdInt == 0) {
        Get.snackbar('通话失败'.tr, '会话标识异常，请重试'.tr);
        return;
      }

      // 3. 获取 LiveKit token（群通话：每成员各自取 token，同一房间多 token）
      final tokenResp = await CallService.getToken(
        session.roomName!,
        currentUserId,
      );

      // 4. 跳转到通话页面（群通话参数；信令由服务端广播，客户端不发 170）
      await Get.toNamed(
        RouterName.videoCall,
        arguments: {
          'wsUrl': tokenResp.wsUrl,
          'token': tokenResp.token,
          'roomName': tokenResp.roomName,
          // 群通话无单一对端：空串兼容现有通话页必填参数（群通话页改造后移除）
          'remoteUserId': '',
          'remoteUserName': conversation.name,
          'isCaller': true,
          'mediaType': mediaType,
          'sessionId': sessionIdInt, // 已校验非零（见 2.5）
          'scene': 2, // 2=group 群聊
          'groupId': groupId,
          'callId': session.callId,
          'groupName': conversation.name,
          'memberIds': inviteeIds,
        },
      );
      // 通话终态消息由服务端程序化落库，回到 chat 页增量拉取合并显示（对齐单聊）
      await _loadHistoryMessages();
      _scrollToBottom();
    } catch (e, s) {
      error('[Chat] 发起群通话失败: $e', s);
      Get.snackbar('通话失败'.tr, '无法发起群通话: @e'.trParams({'e': e.toString()}));
    }
  }

  /// 拉黑守卫（复核1-P1）：会话页发起通话前的旁路拦截。
  /// 优先读内存好友列表（通讯录常驻时零网络），缺失时拉一次好友列表兜底；
  /// 查询失败放行（不阻断正常通话）。
  Future<bool> _isTargetBlocked(String userId) async {
    if (Get.isRegistered<ContactsLogic>()) {
      for (final f in Get.find<ContactsLogic>().friendList) {
        if (f.friendId == userId) return f.blackFlag == true;
      }
    }
    try {
      final resp = await FriendService().getFriendList(
        FriendListRequest(userId: ApiConfig.currentUserId ?? '', pageSize: 100),
      );
      if (resp.success && resp.data != null) {
        for (final f in resp.data!) {
          if (f.friendId == userId) return f.blackFlag == true;
        }
      }
    } catch (e, s) {
      error('[Chat] 拉黑状态查询失败，放行通话: $e', s);
    }
    return false;
  }

  /// 检查通话所需权限
  Future<bool> _checkCallPermissions(int mediaType) async {
    // 麦克风是视频和语音通话都必须的
    final micStatus = await Permission.microphone.request();
    if (!micStatus.isGranted) {
      if (micStatus.isPermanentlyDenied) {
        _showPermissionSettingsDialog('麦克风'.tr);
      } else {
        Get.snackbar('权限不足'.tr, '需要麦克风权限才能通话'.tr);
      }
      return false;
    }

    // 视频通话需要摄像头
    if (mediaType == 1) {
      final cameraStatus = await Permission.camera.request();
      if (!cameraStatus.isGranted) {
        if (cameraStatus.isPermanentlyDenied) {
          _showPermissionSettingsDialog('摄像头'.tr);
        } else {
          Get.snackbar('权限不足'.tr, '需要摄像头权限才能视频通话'.tr);
        }
        return false;
      }
    }

    return true;
  }

  /// 引导用户去系统设置开启权限
  void _showPermissionSettingsDialog(String permissionName) {
    Get.dialog(
      AlertDialog(
        title: Text('@name权限被拒绝'.trParams({'name': permissionName})),
        content: Text(
          '请在系统设置中开启@name权限，以使用通话功能'.trParams({
            'name': permissionName,
          }),
        ),
        actions: [
          TextButton(onPressed: () => Get.back(), child: Text('取消'.tr)),
          TextButton(
            onPressed: () {
              Get.back();
              openAppSettings();
            },
            child: Text('去设置'.tr),
          ),
        ],
      ),
    );
  }
}

/// 软键盘观察者，用于监听软键盘状态变化
class _KeyboardObserver extends WidgetsBindingObserver {
  final VoidCallback onKeyboardShow;
  double _lastBottomInset = 0;
  bool _isProcessing = false; // 防止重复处理

  _KeyboardObserver({required this.onKeyboardShow});

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();

    // 防止重复处理
    if (_isProcessing) return;

    // 获取软键盘高度
    final bottomInset = WidgetsBinding.instance.window.viewInsets.bottom;

    // 只在软键盘从隐藏变为显示时触发回调，避免重复触发
    if (bottomInset > 0 && _lastBottomInset == 0) {
      _isProcessing = true;
      onKeyboardShow();

      // 短暂延迟后重置处理标志
      Timer(Duration(milliseconds: 50), () {
        _isProcessing = false;
      });
    }

    _lastBottomInset = bottomInset;
  }
}

/// 清空指定会话聊天记录的独立实现（SDK 本地 DB + 服务端漫游水位）。
///
/// 聊天页 [ChatLogic.clearChatRecords] 与群信息页共用（CH7W-032：群信息页原
/// 依赖 Get.isRegistered<ChatLogic>() 判断，未进过聊天页就提示「请先进入该群
/// 聊天页后清空」——跨页耦合 ChatLogic 实例；抽公共方法后不依赖任何页面实例）。
///
/// 返回 true = 服务端水位写入成功；false = 服务端失败（本地已清，提示可重试）。
/// 本地/网络异常均不抛出，降级为 warning 日志。
Future<bool> clearChatRecordsStandalone(
  String chatId, {
  http.Client? client,
}) async {
  final imSdkManager = Get.find<IMSDKManager>();
  final appData = Get.find<AppData>();
  // ① SDK 本地 DB（含会话摘要重置）
  try {
    await imSdkManager.clearChatHistory(chatId);
  } catch (e) {
    warning('🧹 清空本地记录失败: $e');
  }
  // ② 服务端漫游水位（失败仅提示，本地已清）
  try {
    // http 1.x 顶层 put 无 client 参数：注入 client（测试）时走 client.put
    final uri = Uri.parse(ApiConstants.clearChatHistory);
    final headers = {
      ...appData.getAuthHeaders(),
      'Content-Type': 'application/json',
    };
    final body = json.encode({'chatId': chatId});
    final resp = client != null
        ? await client.put(uri, headers: headers, body: body)
        : await http.put(uri, headers: headers, body: body);
    final parsed = resp.statusCode == 200 ? json.decode(resp.body) : null;
    if (parsed is! Map || parsed['code'] != 1) {
      warning('🧹 服务端清空水位写入失败: ${resp.statusCode}');
      return false;
    }
    return true;
  } catch (e) {
    warning('🧹 服务端清空水位请求异常: $e');
    return false;
  }
}
