import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:get/get.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/app_event.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_type.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_logic.dart';
import 'package:xzll_im_sdk/src/utils/chat_id_utils.dart';

/// CH7W-003（进程活着档）：退后台收消息弹系统通知。
///
/// 分层定位：app 进程活着（WS 仍连）→ 本服务弹本地通知；进程被杀/真离线
/// → 服务端 MobPush 厂商通道（MobPushService，已建）。两者互补不重复
/// （WS 断开前服务端不下发 MobPush）。
///
/// 微信语义：前台不弹（UI 实时展示）、自己消息不弹、正打开的会话不弹、
/// 系统消息不弹；点击通知跳对应会话。
class MessageNotificationService extends GetxService {
  static const _channelId = 'msg_incoming';
  static const _channelName = '聊天消息';

  final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();
  StreamSubscription<ChatMessage>? _sub;

  /// 是否应为这条消息弹系统通知（纯函数，单测覆盖）
  static bool shouldNotify({
    required ChatMessage message,
    required String currentUserId,
    required String? currentOpenChatId,
    required AppLifecycleState lifecycle,
  }) {
    // 前台（resumed）UI 已实时展示，不弹系统通知（微信同款）
    if (lifecycle == AppLifecycleState.resumed) return false;
    // 自己消息的服务器回显
    if (message.fromUserId == currentUserId) return false;
    // 正打开的会话——实时 UI 已展示
    if (message.chatId == currentOpenChatId && currentOpenChatId != null) {
      return false;
    }
    // 群系统消息（禁言/公告等）不弹
    if (message.type == MessageType.system.code) return false;
    // 通话消息走 CallManager 的来电通知（全屏/高优先级），不重复弹
    if (message.type == MessageType.call.code) return false;
    return true;
  }

  /// 通知正文摘要（复用会话列表同款映射，微信基准）
  static String summaryOf(ChatMessage message) =>
      MessageType.getSummary(message.type, content: message.content);

  @override
  void onInit() {
    super.onInit();
    _initNotifications();
    _sub = AppEvent.onMessageReceived.listen(_onMessage);
    info('[MsgNotify] 消息通知服务已启动（进程活着档）', tag: 'msg_notify');
  }

  @override
  void onClose() {
    _sub?.cancel();
    super.onClose();
  }

  Future<void> _initNotifications() async {
    // Android 13+：POST_NOTIFICATIONS 运行时权限（未授予时 show() 静默不
    // 显示——Mi10 真机实锤，dumpsys 授权列表唯独缺它）。iOS 走
    // DarwinInitializationSettings 自带的系统弹窗
    if (Platform.isAndroid) {
      final status = await Permission.notification.request();
      info('[MsgNotify] 通知权限状态: $status', tag: 'msg_notify');
    }
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(),
    );
    await _notifications.initialize(
      settings,
      onDidReceiveNotificationResponse: _onNotificationTapped,
    );
    if (Platform.isAndroid) {
      const channel = AndroidNotificationChannel(
        _channelId,
        _channelName,
        description: '退后台时的新消息通知',
        importance: Importance.high,
      );
      await _notifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(channel);
    }
  }

  void _onMessage(ChatMessage message) {
    try {
      final me = Get.find<AppData>().user.value.id;
      if (!shouldNotify(
        message: message,
        currentUserId: me,
        currentOpenChatId: AppEvent.currentOpenChatId.value,
        lifecycle:
            WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed,
      )) {
        return;
      }
      _show(message);
    } catch (e, s) {
      error('[MsgNotify] 处理消息通知失败: $e\n$s');
    }
  }

  Future<void> _show(ChatMessage message) async {
    final title = _titleOf(message);
    final body = summaryOf(message);
    const androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      importance: Importance.high,
      priority: Priority.high,
    );
    const details = NotificationDetails(
      android: androidDetails,
      iOS: DarwinNotificationDetails(),
    );
    // 同会话覆盖式更新（最新一条可见，不堆一列）
    await _notifications.show(
      message.chatId.hashCode,
      title,
      body,
      details,
      payload: message.chatId,
    );
    info('[MsgNotify] 已弹通知: $title | $body', tag: 'msg_notify');
  }

  /// 标题：群聊=群名（+发送者）；单聊=对方名。名字从会话列表缓存取，
  /// 取不到降级「新消息」。
  String _titleOf(ChatMessage message) {
    String? name;
    final sender = (message.fromNickname?.isNotEmpty ?? false)
        ? message.fromNickname
        : null;
    try {
      final conv = Get.find<ConversationLogic>()
          .conversationList
          .firstWhereOrNullSafe((c) => c.chatId == message.chatId);
      if (conv != null) {
        name = ChatIdUtils.isGroupChat(message.chatId)
            ? (conv.groupName?.isNotEmpty ?? false
                ? conv.groupName
                : conv.name)
            : (conv.targetUserName?.isNotEmpty ?? false
                ? conv.targetUserName
                : conv.name);
      }
    } catch (_) {
      // ConversationLogic 未注册（冷启动早期）——降级
    }
    if (name == null || name.isEmpty) {
      name = ChatIdUtils.isGroupChat(message.chatId) ? '群聊' : '新消息';
    }
    // 群聊带发送者前缀（微信样式「张三: 内容」拆成标题两行感）
    if (ChatIdUtils.isGroupChat(message.chatId) && sender != null) {
      return '$name · $sender';
    }
    return name;
  }

  void _onNotificationTapped(NotificationResponse response) {
    final chatId = response.payload;
    if (chatId == null || chatId.isEmpty) return;
    try {
      final logic = Get.find<ConversationLogic>();
      final conv =
          logic.conversationList.firstWhereOrNullSafe((c) => c.chatId == chatId);
      if (conv != null) {
        Get.toNamed(RouterName.chat, arguments: conv);
        info('[MsgNotify] 点击通知进入会话: $chatId', tag: 'msg_notify');
      }
    } catch (e) {
      info('[MsgNotify] 点击通知时会话列表未就绪: $e', tag: 'msg_notify');
    }
  }
}

extension _FirstWhereOrNullSafe<E> on Iterable<E> {
  E? firstWhereOrNullSafe(bool Function(E) test) {
    for (final e in this) {
      if (test(e)) return e;
    }
    return null;
  }
}
