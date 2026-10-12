import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_event.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/call_offer_message.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/services/call_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/utils/call_notification_id.dart';
import 'package:xzll_im_flutter_client/utils/incoming_call_policy.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class CallManagerService extends GetxService {
  static CallManagerService get to => Get.find();

  final Rx<CallOfferMessage?> currentCall = Rx<CallOfferMessage?>(null);

  /// 排队等待振铃的群通话邀请（sessionId → offer，feat-call-group design D5）。
  /// 已有来电振铃时群通话邀请不忙线拒，等当前来电结束后再逐个振铃。
  final Map<int, CallOfferMessage> _pendingGroupOffers = {};

  /// 本人正在通话中的 sessionId（通话页存活期间标记，feat-call-group 7.1）。
  /// 主叫发起通话时 currentCall 为空，「本人已在另一通话」的忙线判定只能靠它。
  int? _activeCallSessionId;

  /// 本机参与过的 callId 集合（未读按 member 状态分级·客户端半边）：
  /// 发起/接听进通话页时记录，群聊未打开时 CALL_MSG 终态不再 +1 未读。
  /// FIFO 上限防泄漏（长驻进程只保留最近 N 通话）。
  static const int _maxParticipatedCallIds = 100;
  final Queue<String> _participatedCallIds = Queue();

  StreamSubscription? _offerSub;
  StreamSubscription? _answerSub;
  StreamSubscription? _rejectSub;
  StreamSubscription? _endSub;

  // 本地通知插件
  final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();

  @override
  void onInit() {
    super.onInit();
    _initNotifications();
    _offerSub = AppEvent.onCallOffer.listen(_onCallOffer);
    _answerSub = AppEvent.onCallAnswer.listen(_onCallAnswer);
    _rejectSub = AppEvent.onCallReject.listen(_onCallReject);
    _endSub = AppEvent.onCallEnd.listen(_onCallEnd);
    info('[CallManager] 通话管理服务已启动');
  }

  /// 初始化本地通知
  Future<void> _initNotifications() async {
    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );
    const iosSettings = DarwinInitializationSettings();
    const settings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );

    await _notifications.initialize(
      settings,
      onDidReceiveNotificationResponse: _onNotificationTapped,
    );

    // Android 创建高优先级通话通知渠道
    if (Platform.isAndroid) {
      final channel = AndroidNotificationChannel(
        'call_incoming',
        '来电通知'.tr,
        description: '显示来电通知'.tr,
        importance: Importance.high,
      );
      await _notifications
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.createNotificationChannel(channel);
    }
  }

  /// 点击通知回调
  void _onNotificationTapped(NotificationResponse response) {
    final sessionId = response.payload;
    if (sessionId != null && currentCall.value != null) {
      info('[CallManager] 点击来电通知，跳转到来电页面');
      if (Get.currentRoute != RouterName.incomingCall) {
        Get.toNamed(RouterName.incomingCall, arguments: currentCall.value);
      }
    }
  }

  void _onCallOffer(CallOfferMessage offer) {
    // feat-call-group 7.1：并发归组判定（design D5）——
    // 群通话邀请不触发「已有 currentCall 即忙线自动拒」；同 sessionId 去重；
    // 本人已在任一活跃通话（含主叫发起）仍忙线拒。
    final decision = resolveIncomingCallDecision(
      offer: offer,
      ringing: currentCall.value,
      activeCallSessionId: _activeCallSessionId,
      queuedGroupSessionIds: _pendingGroupOffers.keys.toSet(),
    );
    switch (decision) {
      case IncomingCallDecision.duplicate:
        info('[CallManager] 重复来电邀请，去重忽略: sessionId=${offer.sessionId}');
        return;
      case IncomingCallDecision.busy:
        info('[CallManager] 忙线中，自动拒绝来电: ${offer.sessionId}');
        _autoReject(offer);
        return;
      case IncomingCallDecision.queued:
        info(
          '[CallManager] 已有来电振铃中，群通话邀请排队等待: sessionId=${offer.sessionId}',
        );
        _pendingGroupOffers[offer.sessionId] = offer;
        return;
      case IncomingCallDecision.ring:
        _startRinging(offer);
        return;
    }
  }

  /// 置 currentCall 并按前后台跳来电页/发系统通知
  void _startRinging(CallOfferMessage offer) {
    currentCall.value = offer;

    // 判断应用是否在前台
    final isForeground =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

    if (isForeground) {
      // 前台：直接跳转来电页面
      Get.toNamed(RouterName.incomingCall, arguments: offer);
    } else {
      // 后台：显示系统通知，用户点击后跳转
      _showIncomingCallNotification(offer);
    }
  }

  /// 当前无振铃且不在通话中时，取出一个排队的群通话邀请振铃
  void _ringNextPendingGroupOffer() {
    if (_pendingGroupOffers.isEmpty) return;
    if (currentCall.value != null || _activeCallSessionId != null) return;
    final entry = _pendingGroupOffers.entries.first;
    _pendingGroupOffers.remove(entry.key);
    info('[CallManager] 排队群通话开始振铃: sessionId=${entry.key}');
    _startRinging(entry.value);
  }

  /// 标记本人进入活跃通话（通话页 onInit 调用；发起与接听都进通话页，覆盖两向）。
  /// [callId]：群通话数字串（单聊空串）；同时记录 sessionId 兜底 c2c 场景。
  void markActiveCall(int sessionId, {String? callId}) {
    _activeCallSessionId = sessionId;
    _markParticipated(sessionId.toString());
    if (callId != null && callId.isNotEmpty) {
      _markParticipated(callId);
    }
    info('[CallManager] 进入活跃通话: sessionId=$sessionId callId=$callId');
  }

  /// 记录本机参与过的通话 id（去重 + FIFO 截断防泄漏）
  void _markParticipated(String id) {
    if (id.isEmpty || _participatedCallIds.contains(id)) return;
    _participatedCallIds.addLast(id);
    while (_participatedCallIds.length > _maxParticipatedCallIds) {
      _participatedCallIds.removeFirst();
    }
  }

  /// 本机是否参与过该通话（供未读分级判定，纯查询）
  bool hasParticipated(String callId) =>
      callId.isNotEmpty && _participatedCallIds.contains(callId);

  /// 参与集合快照（未读分级判定入参，避免泄漏内部 Queue）
  Set<String> get participatedCallIdSet => _participatedCallIds.toSet();

  /// 清除活跃通话标记（通话页挂断/onClose 调用）
  void clearActiveCall() {
    if (_activeCallSessionId != null) {
      info('[CallManager] 离开活跃通话: sessionId=$_activeCallSessionId');
    }
    _activeCallSessionId = null;
  }

  /// 显示来电系统通知
  Future<void> _showIncomingCallNotification(CallOfferMessage offer) async {
    // feat-call-group 7.2：群通话通知展示群名+邀请人；单聊保持原文案
    late final String title;
    late final String body;
    if (offer.isGroupCall) {
      title = offer.groupName ?? '群通话'.tr;
      body = '@name 邀请你加入群通话'.trParams({
        'name': offer.fromUserName ?? '用户'.tr,
      });
    } else {
      title = offer.fromUserName ?? '用户'.tr;
      body = offer.isVideo ? '视频通话来电...'.tr : '语音通话来电...'.tr;
    }

    if (Platform.isAndroid) {
      final androidDetails = AndroidNotificationDetails(
        'call_incoming',
        '来电通知'.tr,
        channelDescription: '显示来电通知'.tr,
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.call,
        fullScreenIntent: true,
        autoCancel: false,
        ongoing: true,
        showWhen: false,
      );
      final details = NotificationDetails(android: androidDetails);
      // 任务7：64 位 sessionId 映射为 32 位通知 id，防平台通道溢出（ZoneError）
      await _notifications.show(
        notificationIdFromCallId(offer.sessionId.toString()),
        title,
        body,
        details,
        payload: offer.sessionId.toString(),
      );
    } else if (Platform.isIOS) {
      const iosDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
        interruptionLevel: InterruptionLevel.timeSensitive,
      );
      const details = NotificationDetails(iOS: iosDetails);
      // 任务7：与 Android 同一恒等映射，保持弹出/取消同 id
      await _notifications.show(
        notificationIdFromCallId(offer.sessionId.toString()),
        title,
        body,
        details,
        payload: offer.sessionId.toString(),
      );
    }

    // 同时尝试跳转到来电页面（某些情况下后台也可以跳转）
    try {
      Get.toNamed(RouterName.incomingCall, arguments: offer);
    } catch (e, s) {
      warning('[CallManager] 后台跳转来电页面失败，等待用户点击通知: $e');
    }
  }

  /// 取消来电通知
  Future<void> _cancelCallNotification(int sessionId) async {
    // 任务7：与 _showIncomingCallNotification 同一恒等映射，确保取消到同一条通知
    await _notifications.cancel(notificationIdFromCallId(sessionId.toString()));
  }

  void _onCallAnswer(Map<String, dynamic> data) {
    info('[CallManager] 对方接听: sessionId=${data['sessionId']}');
  }

  void _onCallReject(Map<String, dynamic> data) {
    final sessionId = data['sessionId'] as int;
    info('[CallManager] 对方拒绝: sessionId=$sessionId');
    _cancelCallNotification(sessionId);
    // feat-call-group 7.1：按 sessionId 归组清理，无关拒绝信令不误清当前来电
    _pendingGroupOffers.remove(sessionId);
    if (currentCall.value?.sessionId == sessionId) {
      currentCall.value = null;
    }
    _ringNextPendingGroupOffer();
  }

  void _onCallEnd(Map<String, dynamic> data) {
    final sessionId = data['sessionId'] as int;
    info('[CallManager] 通话结束: sessionId=$sessionId');
    _cancelCallNotification(sessionId);
    // feat-call-group 7.1：按 sessionId 归组清理（173 广播全员可达，
    // 无关结束信令不得误清当前来电/排队邀请）
    _pendingGroupOffers.remove(sessionId);
    if (currentCall.value?.sessionId == sessionId) {
      currentCall.value = null;
    }
    _ringNextPendingGroupOffer();
  }

  Future<void> _autoReject(CallOfferMessage offer) async {
    try {
      final sessionIdStr = offer.sessionId.toString();
      if (offer.isGroupCall) {
        // feat-call-group：群通话上行全走 REST，不发 WebSocket 信令（reason=2 忙线）
        await CallService.rejectGroupCall(sessionIdStr, reason: 2);
        return;
      }
      final appData = Get.find<AppData>();
      final currentUserId = appData.user.value.id;
      await CallService.rejectCall(sessionIdStr, reason: 2);
      IMSDKManager.to.sendCallReject(
        sessionId: sessionIdStr,
        fromUserId: currentUserId,
        toUserId: offer.from.toString(),
        reason: 2,
      );
    } catch (e, s) {
      error('[CallManager] 自动拒绝失败: $e', s);
    }
  }

  void clearCurrentCall() {
    if (currentCall.value != null) {
      _cancelCallNotification(currentCall.value!.sessionId);
    }
    currentCall.value = null;
    // feat-call-group 7.1：当前来电结束，排队群通话接续振铃
    _ringNextPendingGroupOffer();
  }

  @override
  void onClose() {
    _offerSub?.cancel();
    _answerSub?.cancel();
    _rejectSub?.cancel();
    _endSub?.cancel();
    super.onClose();
  }
}
