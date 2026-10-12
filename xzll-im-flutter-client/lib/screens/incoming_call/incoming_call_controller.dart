import 'dart:async';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/app_event.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/call_offer_message.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/services/call_manager_service.dart';
import 'package:xzll_im_flutter_client/services/call_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/services/call_audio_service.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

class IncomingCallController extends GetxController {
  /// 测试注入用（widget test 无法走 Get.arguments 路由）；生产链路走 Get.arguments
  IncomingCallController({CallOfferMessage? offer}) : _injectedOffer = offer;

  final CallOfferMessage? _injectedOffer;
  late CallOfferMessage _offer;

  final _isConnecting = false.obs;
  final _countdown = 30.obs;

  bool get isConnecting => _isConnecting.value;
  int get countdown => _countdown.value;
  String get callerName => _offer.fromUserName ?? '用户'.tr;
  String get callerAvatar => _offer.fromUserAvatar ?? '';
  bool get isVideo => _offer.isVideo;
  CallOfferMessage get offer => _offer;

  // feat-call-group 7.2：群通话来电展示
  bool get isGroupCall => _offer.isGroupCall;
  String get groupName => _offer.groupName ?? '群通话'.tr;
  String get inviterName => _offer.fromUserName ?? '用户'.tr;

  /// 群通话副标题：XX 邀请你加入群通话（N 人）
  String get groupInviteText {
    final count = _offer.inviteeCount ?? 0;
    return count > 0
        ? '@name 邀请你加入群通话（@count 人）'
              .trParams({'name': inviterName, 'count': '$count'})
        : '@name 邀请你加入群通话'.trParams({'name': inviterName});
  }

  Timer? _ringTimeout;
  StreamSubscription? _callEndSub;
  StreamSubscription? _callRejectSub;

  @override
  void onInit() {
    super.onInit();
    _offer = _injectedOffer ?? (Get.arguments as CallOfferMessage);
    _startRingTimeout();
    _listenForRemoteEnd();
    // 播放来电振铃音
    CallAudioService.to.startRingtone();
    // 保持屏幕常亮
    WakelockPlus.enable();
  }

  void _startRingTimeout() {
    _ringTimeout = Timer.periodic(Duration(seconds: 1), (timer) {
      _countdown.value = 30 - timer.tick;
      if (_countdown.value <= 0) {
        timer.cancel();
        reject(reason: 3);
      }
    });
  }

  void _listenForRemoteEnd() {
    _callEndSub = AppEvent.onCallEnd.listen((data) {
      if (data['sessionId'] == _offer.sessionId) {
        _cleanup();
        Get.back();
      }
    });
    _callRejectSub = AppEvent.onCallReject.listen((data) {
      if (data['sessionId'] == _offer.sessionId) {
        _cleanup();
        Get.back();
      }
    });
  }

  Future<void> accept() async {
    if (_isConnecting.value) return;

    // 检查权限
    final hasPermission = await _checkCallPermissions();
    if (!hasPermission) return;

    _isConnecting.value = true;
    _ringTimeout?.cancel();

    try {
      if (_offer.isGroupCall) {
        await _acceptGroupCall();
      } else {
        await _acceptC2cCall();
      }
    } catch (e, s) {
      error('[IncomingCall] 接听失败: $e', s);
      _isConnecting.value = false;
      Get.snackbar('接听失败'.tr, '无法连接到通话服务器'.tr);
    }
  }

  /// 单聊接听：REST 接听 + WebSocket 信令 + 取 token + 进通话页（原链路）
  Future<void> _acceptC2cCall() async {
    final appData = Get.find<AppData>();
    final currentUserId = appData.user.value.id;
    final sessionIdStr = _offer.sessionId.toString();

    // 1. REST API 接听
    // PP-073：服务端拒绝时不要继续发信令（否则主叫可能以为已接通）。
    // 提示用 OkToast 与全局反馈一致；进页流程本身不变（失败时 getToken 会抛，本就进不去）。
    final answered = await CallService.answerCall(sessionIdStr);
    if (!answered) {
      _isConnecting.value = false;
      OkToast.showToast('接听失败，请让对方重新拨打'.tr, err: true);
      return;
    }

    // 2. 发送信令
    IMSDKManager.to.sendCallAnswer(
      sessionId: sessionIdStr,
      fromUserId: currentUserId,
      toUserId: _offer.from.toString(),
    );

    // 3. 获取 LiveKit token
    final tokenResp = await CallService.getToken(
      _offer.roomName,
      currentUserId,
    );

    // 4. 跳转到通话页面
    Get.offNamed(
      RouterName.videoCall,
      arguments: {
        'wsUrl': tokenResp.wsUrl,
        'token': tokenResp.token,
        'roomName': tokenResp.roomName,
        'remoteUserId': _offer.from.toString(),
        'remoteUserName': callerName,
        // ch7w CH7W-015：来电页已有头像，接通后不得丢失——透传给通话页
        'remoteAvatar': callerAvatar,
        'isCaller': false,
        'mediaType': _offer.callType,
        'sessionId': _offer.sessionId,
      },
    );
  }

  /// 群通话接听（feat-call-group 7.2）：REST 接听 + 各自取 token + 进群通话页。
  /// 群通话上行全走 REST，不发 WebSocket 通话信令（170/173 由服务端广播）。
  Future<void> _acceptGroupCall() async {
    final appData = Get.find<AppData>();
    final currentUserId = appData.user.value.id;
    final sessionIdStr = _offer.sessionId.toString();

    // 1. REST 接听（userId 由服务端从鉴权头取）
    await CallService.answerGroupCall(sessionIdStr);

    // 2. 获取 LiveKit token（同一房间多 token，每成员各自取）
    final tokenResp = await CallService.getToken(
      _offer.roomName,
      currentUserId,
    );

    // 3. 进群通话页（参数对齐 chat_logic.initiateGroupCall 的被叫侧，
    //    成员进出画面由 LiveKit Participant 事件驱动）
    Get.offNamed(
      RouterName.videoCall,
      arguments: {
        'wsUrl': tokenResp.wsUrl,
        'token': tokenResp.token,
        'roomName': tokenResp.roomName,
        // 群通话无单一对端：空串兼容通话页必填参数
        'remoteUserId': '',
        'remoteUserName': _offer.groupName ?? callerName,
        'isCaller': false,
        'mediaType': _offer.callType,
        'sessionId': _offer.sessionId,
        'scene': 2,
        'groupId': _offer.groupId ?? '',
        'callId': sessionIdStr,
        'groupName': _offer.groupName ?? '',
        'memberIds': const <String>[],
      },
    );
  }

  Future<void> reject({int reason = 1}) async {
    _cleanup();
    try {
      final sessionIdStr = _offer.sessionId.toString();

      if (_offer.isGroupCall) {
        // feat-call-group：群通话拒绝只走 REST，不发 WebSocket 信令
        await CallService.rejectGroupCall(sessionIdStr, reason: reason);
      } else {
        final appData = Get.find<AppData>();
        final currentUserId = appData.user.value.id;

        await CallService.rejectCall(sessionIdStr, reason: reason);

        IMSDKManager.to.sendCallReject(
          sessionId: sessionIdStr,
          fromUserId: currentUserId,
          toUserId: _offer.from.toString(),
          reason: reason,
        );
      }
    } catch (e, s) {
      error('[IncomingCall] 拒绝失败: $e', s);
    }
    Get.back();
    // feat-call-group 7.1：本地拒后来电槽位释放，排队群通话可接续振铃
    // （放 Get.back() 之后，避免排队来电的跳转被本次出栈顶掉）
    if (Get.isRegistered<CallManagerService>()) {
      CallManagerService.to.clearCurrentCall();
    }
  }

  void _cleanup() {
    _ringTimeout?.cancel();
    _callEndSub?.cancel();
    _callRejectSub?.cancel();
    // 停止振铃音
    if (Get.isRegistered<CallAudioService>()) {
      CallAudioService.to.stopRingtone();
    }
    // 释放屏幕常亮（如果跳转到通话页面，wakelock 会由 VideoCallController 管理）
    WakelockPlus.disable();
  }

  /// 接听前检查权限
  Future<bool> _checkCallPermissions() async {
    final micStatus = await Permission.microphone.request();
    if (!micStatus.isGranted) {
      Get.snackbar('权限不足'.tr, '需要麦克风权限才能通话'.tr);
      return false;
    }
    if (_offer.isVideo) {
      final cameraStatus = await Permission.camera.request();
      if (!cameraStatus.isGranted) {
        Get.snackbar('权限不足'.tr, '需要摄像头权限才能视频通话'.tr);
        return false;
      }
    }
    return true;
  }

  @override
  void onClose() {
    _cleanup();
    super.onClose();
  }
}
