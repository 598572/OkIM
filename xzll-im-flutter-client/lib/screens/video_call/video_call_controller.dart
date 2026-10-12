import 'dart:async';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:get/get.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/app_event.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/services/call_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/services/livekit_service.dart';
import 'package:xzll_im_flutter_client/services/call_audio_service.dart';
import 'package:xzll_im_flutter_client/services/call_manager_service.dart';
import 'package:xzll_im_flutter_client/utils/group_call_policy.dart';
import 'package:xzll_im_flutter_client/api/user_api.dart';
import 'package:xzll_im_flutter_client/screens/chat/widgets/group_call_member_sheet.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

class VideoCallController extends GetxController {
  // 参数（通过Get.arguments传入）
  late String wsUrl;
  late String token;
  late String roomName;
  late String remoteUserId;
  late String remoteUserName;
  late String remoteAvatar; // ch7w CH7W-015：对端头像（语音页/视频占位渲染；单聊发起侧透传）
  late bool isCaller;
  late int mediaType;
  late int sessionId;
  // feat-call-group 6.2：群通话参数（单聊链路不传这些 key，缺省值完全兼容）
  late String groupId; // 群通话群ID；单聊空串
  late String callId; // 群通话会话ID（数字串，REST 上行用）；单聊空串
  late String groupName; // 群通话群名（顶部栏展示）；单聊空串
  late int scene; // 1=单聊（默认），2=群聊

  /// 是否群通话（feat-call-group：scene=2 走宫格/REST 挂断链路）
  bool get isGroupCall => scene == 2;

  // LiveKit 服务
  final LiveKitService _liveKitService = LiveKitService.to;

  // 响应式状态
  final _callDuration = 0.obs;
  final _isConnected = false.obs;
  final _isTalking = false.obs; // feat-call-c2c-experience-03：接听后才 true，区分"拨号中/通话中"
  final _isMuted = false.obs;
  final _isFrontCamera = true.obs;
  // 群通话点击放大：null=宫格态；'__local__'=放大本地画面；其余=远端 identity
  final _enlargedIdentity = Rxn<String>();
  final _isSpeakerOn = true.obs;
  final _connectionState = Rx<ConnectionState>(ConnectionState.disconnected);

  // 计时器
  Timer? _durationTimer;

  // ch7w CH7W-016：主叫未接通超时（被叫离线/不接听时约 60s 自动挂断，对标微信）
  static const Duration ringTimeoutDuration = Duration(seconds: 60);
  Timer? _ringTimeoutTimer;

  // 任务8.2（feat-call-robustness-quality）：重连失败兜底
  Timer? _reconnectTimeoutTimer; // 重连超时计时（约 30s 仍重连中 → 挂断）
  bool _reconnectFailureArmed = false; // 只在观察到重连开始后才判失败（主动挂断不误触发）
  bool _exited = false; // 挂断链路重入守卫

  // 信令监听
  StreamSubscription? _callEndSub;
  StreamSubscription? _callRejectSub;
  StreamSubscription? _callAnswerSub;

  int get callDuration => _callDuration.value;
  bool get isConnected => _isConnected.value;
  bool get isTalking => _isTalking.value;
  bool get isMuted => _isMuted.value;
  bool get isCameraOff => _liveKitService.isCameraOff.value;
  bool get isFrontCamera => _isFrontCamera.value;
  Rxn<String> get enlargedIdentity => _enlargedIdentity;

  /// 切换宫格/全屏（同一格再点一次还原）
  void toggleEnlarge(String identity) {
    _enlargedIdentity.value = _enlargedIdentity.value == identity ? null : identity;
  }
  bool get isSpeakerOn => _isSpeakerOn.value;
  bool get isAudioOnly => mediaType == 2;
  Rx<ConnectionState> get connectionState => _connectionState;
  String get formattedDuration => _formatDuration(_callDuration.value);

  // 对端音轨就绪监听（feat-call-c2c-experience-03 计时兜底/被叫基准）
  Worker? _remoteAudioWorker;

  // 任务8.2：重连状态监听（重连超时/最终失败兜底）
  Worker? _reconnectWorker;

  // feat-call-group 6.2.1：55 分钟提醒只弹一次
  bool _durationLimitWarned = false;

  @override
  void onInit() {
    super.onInit();
    final args = Get.arguments as Map<String, dynamic>;
    wsUrl = args['wsUrl'] as String;
    token = args['token'] as String;
    roomName = args['roomName'] as String;
    remoteUserId = args['remoteUserId'] as String;
    remoteUserName = args['remoteUserName'] as String? ?? '用户'.tr;
    remoteAvatar = args['remoteAvatar'] as String? ?? '';
    isCaller = args['isCaller'] as bool? ?? true;
    mediaType = args['mediaType'] as int? ?? 1;
    sessionId = args['sessionId'] as int? ?? 0;
    // feat-call-group 6.2：群通话参数缺省兼容单聊（单聊链路不传这些 key）
    groupId = args['groupId'] as String? ?? '';
    callId = args['callId'] as String? ?? '';
    groupName = args['groupName'] as String? ?? '';
    scene = args['scene'] as int? ?? 1;
    // feat-call-group 7.1：标记本人进入活跃通话（来电并发判忙线基准；
    // 主叫发起时无 currentCall，忙线判定只能靠这里）
    if (Get.isRegistered<CallManagerService>()) {
      // callId 一并记录：未读按 member 状态分级用（群通话 payload 键）
      CallManagerService.to.markActiveCall(sessionId, callId: callId);
    }
  }

  @override
  void onReady() {
    super.onReady();
    _connect();
    _listenForCallEvents();
    // 呼叫方播放回铃音
    if (isCaller && Get.isRegistered<CallAudioService>()) {
      CallAudioService.to.startRingback();
    }
    // ch7w CH7W-016：主叫 60s 未接通超时兜底（接通时 _startTalking 取消，挂断时清理）
    if (isCaller) {
      _ringTimeoutTimer = Timer(ringTimeoutDuration, _handleRingTimeout);
    }
    // feat-call-c2c-experience-03：对端音轨就绪 → 启动通话计时（两端统一基准 + onCallAnswer 丢失兜底）
    // 主叫靠它兜底 onCallAnswer 单次无 ACK 推送丢失；被叫也以同一基准启动（与 _connect 内的 _startTalking 由 _isTalking 守卫去重）
    _remoteAudioWorker = ever(_liveKitService.remoteAudioReady, (bool ready) {
      if (ready) _startTalking();
    });
    // feat-call-group 6.2：群通话计时基准——首个远端参与者出现即开表
    // （与进房成功兜底、remoteAudioReady 三路同经 _startTalking 守卫去重；单聊不走此路）
    if (isGroupCall) {
      ever(_liveKitService.remoteParticipantTracks, (tracks) {
        if (tracks.isNotEmpty) _startTalking();
      });
    }
    // 保持屏幕常亮
    WakelockPlus.enable();

    // 任务8.2：断线重连兜底——重连中启动 30s 超时；重连结束看最终连接态：
    // 落 disconnected 即最终失败（含 8.3 token 到期被踢），走既有挂断链路退出。
    _reconnectWorker = ever(_liveKitService.isReconnecting, (bool reconnecting) {
      if (reconnecting) {
        _reconnectFailureArmed = true;
        _reconnectTimeoutTimer?.cancel();
        _reconnectTimeoutTimer = Timer(const Duration(seconds: 30), () {
          warning('[VideoCall] 重连超时（30s），走挂断链路退出');
          _handleReconnectFailure();
        });
      } else if (_reconnectFailureArmed) {
        _reconnectFailureArmed = false;
        _reconnectTimeoutTimer?.cancel();
        if (_liveKitService.connectionState.value ==
            ConnectionState.disconnected) {
          warning('[VideoCall] 重连最终失败（连接已断开），走挂断链路退出');
          _handleReconnectFailure();
        }
      }
    });
  }

  /// 任务8.2/8.3：重连最终失败统一出口——不新造退出路径，复用 _cleanupAndGoBack；
  /// 8.3 token 55 分钟到期（连接因 token 失效断开走同一失败路径）按通话时长区分文案。
  void _handleReconnectFailure() {
    if (_exited) return;
    final reachedDurationLimit =
        _callDuration.value >= GroupCallPolicy.warnDurationSeconds;
    _cleanupAndGoBack();
    Get.snackbar(
      '通话已结束'.tr,
      reachedDurationLimit ? '通话时长已达上限'.tr : '网络不稳定，通话连接已断开'.tr,
    );
  }

  void _listenForCallEvents() {
    _callEndSub = AppEvent.onCallEnd.listen((data) {
      if (data['sessionId'] == sessionId) {
        // feat-call-group 6.2：群通话收到 173 END 广播（主持人结束/全员离开，
        // 服务端程序化下发）→ 被动退房，不再上行 endGroupCall（服务端已判终态）。
        // 单聊保持原语义（收到对方挂断仍对称回发信令+REST）。
        _cleanupAndGoBack(endedBySignal: isGroupCall);
      }
    });
    _callRejectSub = AppEvent.onCallReject.listen((data) {
      if (data['sessionId'] == sessionId) {
        _cleanupAndGoBack();
      }
    });
    // 监听对方接听，停止回铃音并启动计时（feat-call-c2c-experience-03：主叫端计时机）
    _callAnswerSub = AppEvent.onCallAnswer.listen((data) {
      if (data['sessionId'] == sessionId) {
        if (Get.isRegistered<CallAudioService>()) {
          CallAudioService.to.stopRingback();
        }
        _startTalking();
      }
    });
  }

  /// 进入通话状态：置 isTalking=true 并启动计时（feat-call-c2c-experience-03）。
  /// 由 onCallAnswer / 对端音轨就绪 / 被叫进页 三路触发，_isTalking 守卫去重防双触发。
  /// feat-call-group 6.2：群通话无 onCallAnswer 信令，首个远端出现/进房成功也走这里，
  /// 故此处统一停回铃音（单聊为 onCallAnswer 之外的兜底，重复调用无副作用）。
  void _startTalking() {
    if (_isTalking.value) return;
    _isTalking.value = true;
    // ch7w CH7W-016：已接通 → 取消主叫未接通超时
    _ringTimeoutTimer?.cancel();
    _ringTimeoutTimer = null;
    if (Get.isRegistered<CallAudioService>()) {
      CallAudioService.to.stopRingback();
    }
    _startDurationTimer();
  }

  /// ch7w CH7W-016：主叫 60s 未接通 → 自动挂断 + 提示「对方暂时无法接听」。
  /// 已接通（_isTalking）或已退出（_exited）不触发；挂断走既有 _cleanupAndGoBack 全链路。
  void _handleRingTimeout() {
    if (_exited || _isTalking.value) return;
    info('[VideoCall] 主叫 60s 未接通，自动挂断');
    _cleanupAndGoBack();
    OkToast.showToast('对方暂时无法接听'.tr);
  }

  /// 连接到LiveKit房间
  Future<void> _connect() async {
    final success = await _liveKitService.connect(wsUrl, token);
    if (success) {
      _isConnected.value = true;
      // 语音通话不启动摄像头
      if (!isAudioOnly) {
        // 单聊走高清档（1080p/2.5Mbps/关 simulcast）；群聊默认档（720p/1.5Mbps/simulcast）
        await _liveKitService.startCamera(hd: !isGroupCall);
      }
      await _liveKitService.startMicrophone();
      // feat-call-c2c-experience-03：不在连接成功即计时（未接通也计时 bug 根因）。
      // 被叫端进页即代表已接听（incoming_call_controller.accept 已先调 answerCall REST）；
      // 主叫端等 onCallAnswer 或对端音轨就绪（兜底）才计时。
      if (!isCaller) {
        _startTalking();
      }
      // feat-call-group 6.2：群通话自己进房成功即开表（不等首个远端出现，
      // 两路触发经 _startTalking 的 _isTalking 守卫去重；单聊不进此分支）
      if (isGroupCall) {
        _startTalking();
      }
    } else {
      Get.snackbar('连接失败'.tr, '无法连接到音视频服务器'.tr);
    }
  }

  /// 开始计时（feat-call-c2c-experience-03：先 cancel 旧 timer 防双触发，不重置 _callDuration 累加值）
  void _startDurationTimer() {
    _durationTimer?.cancel();
    _durationTimer = Timer.periodic(Duration(seconds: 1), (timer) {
      _callDuration.value++;
      // feat-call-group 6.2.1：群通话 55 分钟提醒（token 1h 留 5 分钟缓冲，
      // 只提示不强制挂断；once 标志防重复弹出）
      if (isGroupCall &&
          !_durationLimitWarned &&
          GroupCallPolicy.shouldWarnDuration(_callDuration.value)) {
        _durationLimitWarned = true;
        Get.snackbar('通话即将结束'.tr, '群通话已达 55 分钟，1 小时后将自动断开，请尽快结束'.tr);
      }
    });
  }

  /// 格式化时长 mm:ss
  String _formatDuration(int seconds) {
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  /// 静音/取消静音
  void toggleMute() {
    _isMuted.value = !_isMuted.value;
    _liveKitService.muteMicrophone(_isMuted.value);
  }

  /// 开关摄像头（状态由 LiveKitService 单一维护，design D4 消除双重 _isCameraOff）
  void toggleCamera() {
    _liveKitService.toggleCamera();
  }

  /// 切换前后摄像头
  void switchCamera() async {
    _isFrontCamera.value = !_isFrontCamera.value;
    await _liveKitService.switchCamera();
  }

  /// 切换扬声器
  void toggleSpeaker() {
    _isSpeakerOn.value = !_isSpeakerOn.value;
    try {
      Hardware.instance.setSpeakerphoneOn(_isSpeakerOn.value);
    } catch (e, s) {
      error('[VideoCall] 切换扬声器失败: $e', s);
    }
  }

  /// 挂断
  /// 增补：通话中追加邀请（主持人拉人，specs「通话中追加邀请」）。
  /// 仅发起人（isCaller 且群通话）可调：拉群成员 → 过滤已在房/发起人 → 选人 sheet → REST invite-more。
  /// 服务端二次校验（去重/上限/群籍），客户端过滤只为省一次无谓请求。
  Future<void> inviteMore() async {
    if (!isGroupCall || !isCaller) return;
    try {
      // 在房成员（本地 + 远端 identity），加上自己——这些不再出现在选人列表
      final inRoom = <String>{};
      final appData = Get.find<AppData>();
      final selfId = appData.user.value.id;
      if (selfId.isNotEmpty) inRoom.add(selfId);
      inRoom.addAll(_liveKitService.remoteParticipantTracks.map((t) => t.identity));

      final members = await UserApi.getGroupMembers(groupId: groupId);
      final names = <String, String>{};
      final avatars = <String, String>{};
      for (final m in members) {
        final uid = (m['userId'] ?? '').toString();
        if (uid.isEmpty || inRoom.contains(uid)) continue;
        names[uid] = (m['nickname'] ?? m['userName'] ?? uid).toString();
        final avatar = m['headImage'];
        if (avatar != null && avatar.toString().isNotEmpty) avatars[uid] = avatar.toString();
      }
      if (names.isEmpty) {
        Get.snackbar('提示'.tr, '没有可邀请的群成员'.tr);
        return;
      }

      final selected = await Get.bottomSheet<List<String>>(
        GroupCallMemberSheet(
          mediaType: mediaType,
          memberNames: names,
          memberAvatars: avatars,
        ),
        isScrollControlled: true,
        ignoreSafeArea: false,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
      );
      if (selected == null || selected.isEmpty) return;

      await CallService.inviteMoreToGroupCall(callId, selected);
      Get.snackbar('提示'.tr, '已向 @count 人发送邀请'.trParams({'count': '${selected.length}'}));
    } catch (e, s) {
      Get.snackbar('提示'.tr, '追加邀请失败，请稍后重试'.tr);
      error('[VideoCall] 追加邀请失败: $e', s);
    }
  }

  void hangUp() {
    _cleanupAndGoBack();
  }

  /// [endedBySignal]：收到 173 END 广播被动退房（仅群通话为 true，跳过上行结束请求）。
  void _cleanupAndGoBack({bool endedBySignal = false}) {
    _exited = true; // 任务8.2：挂断链路重入守卫（重连失败兜底/主动挂断互斥）
    _durationTimer?.cancel();
    _ringTimeoutTimer?.cancel(); // ch7w CH7W-016：挂断清理未接通超时
    _ringTimeoutTimer = null;
    _reconnectTimeoutTimer?.cancel();
    _reconnectFailureArmed = false;
    _remoteAudioWorker?.dispose();
    _reconnectWorker?.dispose();
    _callEndSub?.cancel();
    _callRejectSub?.cancel();
    _callAnswerSub?.cancel();

    // 播放结束提示音并停止回铃音
    if (Get.isRegistered<CallAudioService>()) {
      CallAudioService.to.playEndTone();
    }


    final duration = _callDuration.value;
    final sessionIdStr = sessionId.toString();
    final appData = Get.find<AppData>();
    final currentUserId = appData.user.value.id;

    if (isGroupCall) {
      // feat-call-group 6.2：群通话挂断语义——REST endGroupCall：
      // 发起人挂断=主持人结束通话；成员挂断=本人退出（服务端聚合判全员离开）。
      // 群通话不发 sendCallEnd 信令（173 由服务端程序化广播）；
      // 被 END 广播触发的被动退房不再上行（服务端已判终态）。
      if (!endedBySignal) {
        try {
          CallService.endGroupCall(
            callId.isNotEmpty ? callId : sessionIdStr,
          );
        } catch (e, s) {
          error('[VideoCall] 结束群通话API失败: $e', s);
        }
      }
    } else {
      // 单聊：发送通话结束信令（保持原链路）
      IMSDKManager.to.sendCallEnd(
        sessionId: sessionIdStr,
        fromUserId: currentUserId,
        toUserId: remoteUserId,
        duration: duration,
      );

      // REST API 记录通话结束
      try {
        CallService.endCall(sessionIdStr, duration: duration);
      } catch (e, s) {
        error('[VideoCall] 结束通话API失败: $e', s);
      }
    }

    // 清除通话管理器状态
    if (Get.isRegistered<CallManagerService>()) {
      CallManagerService.to.clearCurrentCall();
      CallManagerService.to.clearActiveCall();
    }

    _liveKitService.disconnect();
    WakelockPlus.disable();
    Get.back(result: {'duration': duration});
  }

  @override
  void onClose() {
    _durationTimer?.cancel();
    _ringTimeoutTimer?.cancel(); // ch7w CH7W-016：页面销毁兜底清理
    _ringTimeoutTimer = null;
    _reconnectTimeoutTimer?.cancel();
    _remoteAudioWorker?.dispose();
    _reconnectWorker?.dispose();
    _callEndSub?.cancel();
    _callRejectSub?.cancel();
    _callAnswerSub?.cancel();
    if (Get.isRegistered<CallAudioService>()) {
      CallAudioService.to.stopAll();
    }
    // feat-call-group 7.1：兜底清除活跃通话标记（正常路径在 _cleanupAndGoBack 清）
    if (Get.isRegistered<CallManagerService>()) {
      CallManagerService.to.clearActiveCall();
    }
    WakelockPlus.disable();
    _liveKitService.disconnect();
    super.onClose();
  }
}
