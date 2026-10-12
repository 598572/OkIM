import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/app_event.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/constant/constant.dart';
import 'package:xzll_im_flutter_client/models/domain/friend_request_push_message.dart';
import 'package:xzll_im_flutter_client/models/enum/web_socket_status.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/services/friend_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/screens/contacts/contacts_logic.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_logic.dart';
import 'package:xzll_im_flutter_client/services/user_info_service.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/utils/message_notify_policy.dart';
import 'package:xzll_im_sdk/xzll_im_sdk.dart';

class HomeLogic extends GetxService {
  final AppData appData = Get.find<AppData>();
  final IMSDKManager imSdkManager = Get.find<IMSDKManager>();
  final FriendService _friendService = FriendService();

  final RxInt currentIndex = 0.obs;
  final RxInt friendTabBadgeCount = 0.obs;
  final RxInt totalUnreadCount = 0.obs;
  final RxBool hasDiscoverNew = false.obs;

  /// 事件流订阅
  StreamSubscription<WebSocketStatus>? _webSocketStatusSubscription;
  StreamSubscription? _friendRequestSubscription;
  StreamSubscription<ChatMessage>? _messageNotifySubscription;

  @override
  void onInit() {
    super.onInit();
    _webSocketStatusSubscription = AppEvent.webSocketStatus.listen(
      _webSocketStatusChanged,
    );
    loadFriendTabBadgeCount();
    _setupFriendRequestListener();
    _setupUnreadCountListener();
    _setupMessageNotificationListener();
  }

  @override
  void onReady() async {
    super.onReady();
    await init();
  }

  void _webSocketStatusChanged(WebSocketStatus status) async {
    info("WebSocketStatus: ${status.name}");
    if (status == WebSocketStatus.connected) {
      info('✅ WebSocket已连接，会话列表会自动更新');
      // 走查12项#12加固：重连后离线同步会补写未读到 SDK DB，重算一次角标
      // （幂等：loadConversations/离线同步完成的广播也会再触发）。
      _calculateTotalUnreadCount();
    }
  }

  void changePage(int index) {
    // ✅ 禁用重复点击，避免不必要的状态更新
    if (index != currentIndex.value) {
      currentIndex.value = index;
      // ✅ 不再需要pageController，IndexedStack会自动切换
      // 切到通讯录 tab 自动刷新（走查8轮：在线状态/个性签名此前必须
      // 手动下拉刷新才是最新——IndexedStack 切换不触发 onInit）
      if (index == 1 && Get.isRegistered<ContactsLogic>()) {
        Get.find<ContactsLogic>().refreshFriendList();
      }
    }
  }

  Future<void> init() async {
    // ✅ SDK自动处理数据库初始化，无需手动操作
    // WebSocket已在SDK中自动管理，无需手动初始化
    if (!imSdkManager.isInitialized) {
      await imSdkManager.init();
    }
  }

  /// 加载朋友Tab红点数量
  Future<void> loadFriendTabBadgeCount() async {
    try {
      final response = await _friendService.getReceivedRequests(
        appData.user.value.id,
      );
      if (response.success && response.data != null) {
        final pendingRequests = response.data!
            .where((request) => request.status == 0)
            .length;
        friendTabBadgeCount.value = pendingRequests;
        info('🔴 朋友Tab红点数量: ${friendTabBadgeCount.value}');
      }
    } catch (e, s) {
      info('⚠️ 加载朋友Tab红点失败: $e');
    }
  }

  /// 清除朋友Tab红点
  void clearFriendTabBadge() {
    friendTabBadgeCount.value = 0;
    info('✅ 已清除朋友Tab红点');
  }

  /// 设置好友申请推送监听
  void _setupFriendRequestListener() {
    _friendRequestSubscription = AppEvent.onFriendRequestPush.stream.listen((
      FriendRequestPushMessage pushMessage,
    ) {
      info("🔔 收到好友申请推送: ${pushMessage.pushContent}");
      _handleFriendRequestPush(pushMessage);
    });
  }

  /// 设置未读消息数监听
  void _setupUnreadCountListener() {
    // 监听 ConversationLogic 列表更新完成后重新计算总未读数（避免竞态导致首条消息遗漏）
    AppEvent.onConversationListChanged.listen((_) {
      _calculateTotalUnreadCount();
    });
    // 兜底：也监听原始事件（处理 ConversationLogic 未注册的情况）
    AppEvent.onConversationUpdated.listen((_) {
      if (!Get.isRegistered<ConversationLogic>()) {
        _calculateTotalUnreadCount();
      }
    });
    // 初始计算
    _calculateTotalUnreadCount();
  }

  /// 设置消息提醒监听（前台收到新消息时弹 in-app banner）
  ///
  /// 仅前台 + 非当前会话 + 非自己发 + 非系统/撤回消息时弹横幅（判定逻辑见
  /// [decideMessageNotification]）。后台依赖图标 badge（BadgeService）与远程
  /// 推送兜底；本地系统通知受限于通知层统一问题（与 CallManagerService 的
  /// flutter_local_notifications plugin/回调冲突），暂未接入。
  void _setupMessageNotificationListener() {
    _messageNotifySubscription = AppEvent.onMessageReceived.listen(
      _onNewMessageForNotify,
    );
  }

  /// 收到新消息时的提醒处理
  Future<void> _onNewMessageForNotify(ChatMessage message) async {
    // NP-13：策略函数的 senderName 此前从未被传入——横幅标题恒为裸 userId
    // （真机 device/30 实锤「146539089920 + 吃了吗」）。发送者昵称解析：
    // 缓存命中秒回，未命中走批量接口；失败回退 userId（宁可弹不漏）。
    String senderName = '';
    try {
      final ui = await UserInfoService.getUserInfo(message.fromUserId);
      senderName = (ui?.userFullName ?? ui?.userName ?? '').trim();
    } catch (_) {}

    try {
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      // 仅明确进入后台(paused)时视为后台；其余状态(含启动初期 null)按前台处理，
      // 宁可弹也不漏。
      final isAppForeground = lifecycle != AppLifecycleState.paused;

      // 免打扰：查该会话是否被静音（ConversationLogic 列表里的 isMuted）。
      // 走查9轮：列表未就绪时漏判会误弹横幅——未命中会话视为非免打扰
      // （收到消息时列表通常已含该会话；启动初期兜底保守处理）
      bool isConversationMuted = false;
      bool foundInList = false;
      try {
        if (Get.isRegistered<ConversationLogic>()) {
          final list = Get.find<ConversationLogic>().conversationList;
          for (final c in list) {
            if (c.chatId == message.chatId) {
              isConversationMuted = c.isMuted;
              foundInList = true;
              break;
            }
          }
        }
      } catch (_) {}
      if (foundInList && isConversationMuted) {
        return; // 免打扰会话不弹横幅
      }

      final decision = decideMessageNotification(
        messageType: message.type,
        fromUserId: message.fromUserId,
        currentUserId: appData.user.value.id,
        chatId: message.chatId,
        currentOpenChatId: AppEvent.currentOpenChatId.value,
        isAppForeground: isAppForeground,
        isConversationMuted: isConversationMuted,
        senderName: senderName,
        contentText: message.content,
      );

      if (decision.kind == MessageNotifyKind.inAppBanner) {
        _showInAppMessageBanner(decision, message);
      }
    } catch (e, s) {
      error('⚠️ 消息提醒判定失败: $e', s);
    }
  }

  /// 显示前台消息横幅（样式参考好友申请的 Get.snackbar）
  void _showInAppMessageBanner(
    MessageNotifyDecision decision,
    ChatMessage message,
  ) {
    final isGroup =
        message.chatId.isNotEmpty && ChatIdUtils.isGroupChat(message.chatId);

    Get.snackbar(
      decision.title,
      decision.body,
      icon: const Icon(Icons.message, color: Colors.white),
      backgroundColor: Colors.blue,
      colorText: Colors.white,
      duration: const Duration(seconds: 3),
      mainButton: TextButton(
        onPressed: () => _navigateToChat(message, isGroup),
        child: Text('查看'.tr, style: TextStyle(color: Colors.white)),
      ),
    );

    info('🔔 已弹消息横幅: title=${decision.title}, body=${decision.body}');
  }

  /// 跳转到对应会话（跳转契约与 MobPushService 一致：单聊传 targetUserId+chatId，
  /// 群聊传 chatId+groupId）
  void _navigateToChat(ChatMessage message, bool isGroup) {
    try {
      if (isGroup) {
        // chatId 格式: 100-2-{groupId}
        String? groupId;
        final parts = message.chatId.split('-');
        if (parts.length >= 3) {
          groupId = parts.skip(2).join('-');
        }
        Get.toNamed(
          RouterName.groupChat,
          // groupChat 同样走 ChatView/ChatLogic，契约同 c2c：传 Conversation
          arguments: Conversation(
            name: groupId ?? message.chatId,
            headImage: '',
            lastMessage: '',
            timestamp: '',
            userId: Get.find<AppData>().user.value.id,
            unreadCount: 0,
            chatType: 2,
            groupId: groupId ?? '',
            chatId: message.chatId,
          ),
        );
      } else {
        Get.toNamed(
          RouterName.chat,
          // 与 redial 同契约：ChatLogic.onInit 强转 Conversation，传 Map 必崩
          arguments: Conversation(
            name: message.fromNickname ?? message.fromUserId,
            headImage: message.fromAvatar ?? '',
            lastMessage: '',
            timestamp: '',
            userId: Get.find<AppData>().user.value.id,
            unreadCount: 0,
            chatType: 1,
            targetUserId: message.fromUserId,
            chatId: message.chatId,
          ),
        );
      }
    } catch (e, s) {
      error('⚠️ 跳转会话失败: $e', s);
    }
  }

  /// 计算总未读消息数（优先从内存会话列表计算，确保实时一致）
  Future<void> _calculateTotalUnreadCount() async {
    try {
      // ✅ 优先从CeonversationLogic内存列表计算（更实时）
      if (Get.isRegistered<ConversationLogic>()) {
        final conversationLogic = Get.find<ConversationLogic>();
        int total = 0;
        for (final conv in conversationLogic.conversationList) {
          total += conv.unreadCount;
        }
        totalUnreadCount.value = total;
        return;
      }
      // 备降：从SDK数据库读取
      final conversations = await imSdkManager.getConversations();
      int total = 0;
      for (final conv in conversations) {
        total += (conv['unreadCount'] as int?) ?? 0;
      }
      totalUnreadCount.value = total;
    } catch (e, s) {
      info('⚠️ 计算未读数失败: $e');
    }
  }

  /// 处理好友申请推送
  void _handleFriendRequestPush(FriendRequestPushMessage pushMessage) {
    if (pushMessage.isNewRequest) {
      friendTabBadgeCount.value++;
      info("🔴 朋友Tab红点更新为: ${friendTabBadgeCount.value}");
    }

    // 显示推送通知
    Get.snackbar(
      pushMessage.pushTitle ?? '好友通知',
      pushMessage.pushContent ?? '',
      icon: Icon(
        pushMessage.isNewRequest ? Icons.person_add : Icons.notifications,
        color: Colors.white,
      ),
      backgroundColor: pushMessage.isNewRequest ? Colors.purple : Colors.green,
      colorText: Colors.white,
      duration: const Duration(seconds: 4),
      mainButton: TextButton(
        onPressed: () {
          // 直接跳转到好友申请页面
          Get.toNamed(RouterName.friendRequest);
        },
        child: Text('查看'.tr, style: TextStyle(color: Colors.white)),
      ),
    );

    info("✅ 好友申请推送处理完成");
  }

  @override
  void onClose() {
    // 清理订阅
    _webSocketStatusSubscription?.cancel();
    _friendRequestSubscription?.cancel();
    _messageNotifySubscription?.cancel();
    super.onClose();
  }
}
