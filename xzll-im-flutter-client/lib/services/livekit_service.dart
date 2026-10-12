import 'dart:async';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/remote_participant_track.dart';
import 'package:xzll_im_flutter_client/utils/reconnect_state.dart';
import 'package:get/get.dart';
import 'package:livekit_client/livekit_client.dart';

/// LiveKit 音视频服务
/// 单例 GetxService，管理 LiveKit Room 生命周期
///
/// 6.1 多参与者改造：远端轨道按 identity 维护在 [remoteParticipantTracks]（群通话宫格消费），
/// 单聊兼容视图（[remoteVideoTrack]/[remoteVideoMuted]/[remoteAudioReady]）从列表派生，单聊链路不改。
/// 事件接线（Room.events 类型化回调）依赖 livekit native，单测钉不住，需真机验证。
class LiveKitService extends GetxService {
  static LiveKitService get to => Get.find<LiveKitService>();

  Room? _room;
  LocalParticipant? _localParticipant;
  LocalAudioTrack? _localAudioTrack;
  EventsListener<RoomEvent>? _roomEventListener;

  // 响应式状态
  // 远端参与者轨道列表（群通话宫格 UI 消费，按 identity 索引）
  final _remoteParticipantTracks = <RemoteParticipantTrack>[].obs;
  // ↓ 单聊兼容视图：由 _syncLegacyViews 从参与者列表派生，勿直接写
  final _remoteVideoTrack = Rx<VideoTrack?>(null);
  final _remoteVideoMuted = false.obs;
  final _localVideoTrack = Rx<LocalVideoTrack?>(null);
  final _isMuted = false.obs;
  final _isCameraOff = false.obs;
  final _connectionState = Rx<ConnectionState>(ConnectionState.disconnected);
  // 对端音轨就绪（feat-call-c2c-experience-03：通话计时统一基准 + onCallAnswer 丢失兜底）
  final _remoteAudioReady = false.obs;
  // 任务8.1（feat-call-robustness-quality）：Room 断线重连中标记，通话页遮罩消费
  final _isReconnecting = false.obs;

  /// 远端参与者轨道列表（多参与者，宫格 UI 消费）
  RxList<RemoteParticipantTrack> get remoteParticipantTracks =>
      _remoteParticipantTracks;

  /// 首个远端参与者（单聊即唯一对端；宫格调试/兜底也可用）
  RemoteParticipantTrack? get firstRemoteParticipant =>
      _remoteParticipantTracks.isNotEmpty ? _remoteParticipantTracks.first : null;

  Rx<VideoTrack?> get remoteVideoTrack => _remoteVideoTrack;
  RxBool get remoteVideoMuted => _remoteVideoMuted;
  Rx<LocalVideoTrack?> get localVideoTrack => _localVideoTrack;
  RxBool get isMuted => _isMuted;
  RxBool get isCameraOff => _isCameraOff;
  Rx<ConnectionState> get connectionState => _connectionState;
  RxBool get remoteAudioReady => _remoteAudioReady;
  RxBool get isReconnecting => _isReconnecting;

  /// 连接到 LiveKit 房间
  Future<bool> connect(String wsUrl, String token) async {
    try {
      _room = Room(
        // adaptiveStream=false：订阅端始终请求最高 simulcast 层。开 true 时按渲染组件尺寸要层，
      // Flutter 侧尺寸上报不稳/宫格小格会被喂低层（120~180p），是「码率调高了仍模糊」的第二根因。
      // dynacast 保留：发布端按订阅需求动态开关轨道，省带宽。
      roomOptions: RoomOptions(adaptiveStream: false, dynacast: true),
      );

      _isReconnecting.value = false;
      _room!.addListener(_onRoomUpdate);
      _setUpRoomEventListeners();

      await _room!.connect(
        wsUrl,
        token,
        connectOptions: ConnectOptions(autoSubscribe: true),
      );

      _localParticipant = _room!.localParticipant;
      _connectionState.value = ConnectionState.connected;
      // 兜底：connect 前已在房间的参与者不触发 ParticipantConnected，全量对账补一次
      _onRoomUpdate();

      return true;
    } catch (e, s) {
      debug('[LiveKit] 连接失败: $e');
      _connectionState.value = ConnectionState.disconnected;
      return false;
    }
  }

  /// 类型化事件接线（livekit_client 2.x Room.events）
  /// 成员进出/轨道发布订阅变化实时 upsert/remove，_onRoomUpdate 全量对账兜底。
  /// 事件时序依赖 native 信令，标注真机验证（群通话成员进出渲染）。
  void _setUpRoomEventListeners() {
    final listener = _room!.createListener();
    _roomEventListener = listener;
    listener
      ..on<ParticipantConnectedEvent>(
        (event) => _upsertFromParticipant(event.participant),
      )
      ..on<ParticipantDisconnectedEvent>(
        (event) => _removeParticipant(event.participant.identity),
      )
      ..on<TrackPublishedEvent>((e) => _onRemoteTrackEvent(e.participant))
      ..on<TrackUnpublishedEvent>((e) => _onRemoteTrackEvent(e.participant))
      ..on<TrackSubscribedEvent>((e) => _onRemoteTrackEvent(e.participant))
      ..on<TrackUnsubscribedEvent>((e) => _onRemoteTrackEvent(e.participant))
      ..on<TrackMutedEvent>((e) => _onRemoteTrackEvent(e.participant))
      ..on<TrackUnmutedEvent>((e) => _onRemoteTrackEvent(e.participant))
      // 任务8.1：断线重连事件接线（依赖 native 信令，真机验证）。
      // 状态翻转经 resolveReconnecting 纯函数推导（单测钉死）。
      ..on<RoomReconnectingEvent>(
        (e) => _applyReconnectEvent(ReconnectEventKind.reconnecting),
      )
      ..on<RoomReconnectedEvent>(
        (e) => _applyReconnectEvent(ReconnectEventKind.reconnected),
      )
      // RoomDisconnectedEvent：主动挂断（本端 disconnect）与服务端踢/token 失效
      // 最终离线都会走这里；服务侧重连事件不区分，由通话页 armed 守卫区分场景
      ..on<RoomDisconnectedEvent>(
        (e) => _applyReconnectEvent(ReconnectEventKind.disconnected),
      );
  }

  /// 任务8.1：重连状态翻转 + 连接态同步（reconnected 恢复 connected，
  /// disconnected 落 disconnected，供通话页判定重连最终失败）
  void _applyReconnectEvent(ReconnectEventKind kind) {
    _isReconnecting.value = resolveReconnecting(_isReconnecting.value, kind);
    switch (kind) {
      case ReconnectEventKind.reconnecting:
        debug('[LiveKit] 连接断开，重连中');
        break;
      case ReconnectEventKind.reconnected:
        _connectionState.value = ConnectionState.connected;
        debug('[LiveKit] 重连成功');
        break;
      case ReconnectEventKind.disconnected:
        _connectionState.value = ConnectionState.disconnected;
        break;
    }
  }

  /// 轨道类事件统一入口：本端轨道事件不入远端列表
  void _onRemoteTrackEvent(Participant participant) {
    if (participant is! RemoteParticipant) return;
    _upsertFromParticipant(participant);
  }

  /// 从 RemoteParticipant 当前发布状态构建快照并 upsert
  void _upsertFromParticipant(RemoteParticipant participant) {
    _commitTracks(
      upsertRemoteParticipantTrack(
        _remoteParticipantTracks.toList(),
        _snapshotFromParticipant(participant),
      ),
    );
  }

  /// 移除已离场参与者
  void _removeParticipant(String identity) {
    _commitTracks(
      removeRemoteParticipantTrack(_remoteParticipantTracks.toList(), identity),
    );
  }

  /// 遍历参与者发布状态构建快照（纯数据提取，语义与单聊旧版一致）
  RemoteParticipantTrack _snapshotFromParticipant(RemoteParticipant p) {
    VideoTrack? video;
    AudioTrack? audio;
    var hasAudio = false;
    var videoMuted = false;
    for (final publication in p.videoTrackPublications) {
      // 对端摄像头 mute 状态（design D4）
      videoMuted = publication.muted;
      final track = publication.track;
      if (track is VideoTrack) {
        video = track;
      }
    }
    // 对端音频轨道就绪 = 对方真正入房可通话（feat-call-c2c-experience-03 计时基准/兜底）
    for (final publication in p.audioTrackPublications) {
      final track = publication.track;
      if (track is AudioTrack) {
        audio = track;
        hasAudio = true;
      }
    }
    return RemoteParticipantTrack(
      identity: p.identity,
      name: p.name.isNotEmpty ? p.name : null,
      videoTrack: video,
      audioTrack: audio,
      hasAudio: hasAudio,
      videoMuted: videoMuted,
    );
  }

  /// 提交新列表：内容无变化跳过赋值（_onRoomUpdate 每个事件都触发，防多余重建）
  void _commitTracks(List<RemoteParticipantTrack> next) {
    if (_participantTracksEquals(_remoteParticipantTracks.toList(), next)) {
      return;
    }
    _remoteParticipantTracks.assignAll(next);
    _syncLegacyViews();
  }

  /// 单聊兼容视图派生：首个远端的视频/静音 + 任一远端音轨就绪
  void _syncLegacyViews() {
    final first = firstRemoteParticipant;
    _remoteVideoTrack.value = first?.videoTrack;
    _remoteVideoMuted.value = first?.videoMuted ?? false;
    _remoteAudioReady.value =
        _remoteParticipantTracks.any((t) => t.hasAudio);
  }

  /// 逐项相等判断（RemoteParticipantTrack 实现 ==，track 用 identical 判等）
  bool _participantTracksEquals(
    List<RemoteParticipantTrack> a,
    List<RemoteParticipantTrack> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// 启动摄像头。[hd]=true 用于单聊（1080p + 2.5Mbps + 关 simulcast 单层满质量）；
  /// 群聊默认 720p + 1.5Mbps + simulcast（多人带宽友好，弱网降层保流畅）。
  /// 画质优化背景：不传 publishOptions 时 livekit_client 默认摄像头码率仅 ≈500kbps，
  /// 720p 被压糊（远端模糊、本地预览清楚的根因）。
  Future<void> startCamera({bool frontCamera = true, bool hd = false}) async {
    try {
      final videoTrack = await LocalVideoTrack.createCameraTrack(
        CameraCaptureOptions(
          cameraPosition: frontCamera
              ? CameraPosition.front
              : CameraPosition.back,
          params: hd ? VideoParametersPresets.h1080_169 : VideoParametersPresets.h720_169,
          maxFrameRate: 30,
        ),
      );

      await _localParticipant?.publishVideoTrack(
        videoTrack,
        publishOptions: VideoPublishOptions(
          videoEncoding: VideoEncoding(
            maxBitrate: hd ? 2500000 : 2200000,
            maxFramerate: 30,
          ),
          simulcast: !hd,
          // H.264:安卓硬编同码率画质明显优于默认 VP8(服务端实测 720p@1.3Mbps VP8 仍偏软);
          // 失败时 backupCodec 自动回退 VP8
          videoCodec: 'h264',
          // 带宽波动时保分辨率、降帧率——默认 balanced 会连分辨率一起降,画面变"糊"
          degradationPreference: DegradationPreference.maintainResolution,
        ),
      );
      _localVideoTrack.value = videoTrack;
      _isCameraOff.value = false;
    } catch (e, s) {
      debug('[LiveKit] 启动摄像头失败: $e');
    }
  }

  /// 启动麦克风
  Future<void> startMicrophone() async {
    try {
      _localAudioTrack = await LocalAudioTrack.create();
      await _localParticipant?.publishAudioTrack(_localAudioTrack!);
      _isMuted.value = false;
    } catch (e, s) {
      debug('[LiveKit] 启动麦克风失败: $e');
    }
  }

  /// 静音/取消静音
  void muteMicrophone(bool muted) {
    if (muted) {
      _localAudioTrack?.mute();
    } else {
      _localAudioTrack?.unmute();
    }
    _isMuted.value = muted;
  }

  /// 开关摄像头（feat-call-c2c-experience design D4：publisher mute/unmute，发 LiveKit signal 同步订阅方）
  /// 改自旧 stop()/start()——stop() 不可逆停止捕获器且不发 signal，导致对端冻最后一帧、重开不恢复
  void toggleCamera() {
    if (_isCameraOff.value) {
      _localVideoTrack.value?.unmute();
      _isCameraOff.value = false;
    } else {
      _localVideoTrack.value?.mute();
      _isCameraOff.value = true;
    }
  }

  /// 切换前后摄像头
  Future<void> switchCamera() async {
    final videoTrack = _localVideoTrack.value;
    if (videoTrack == null) return;
    final devices = await Hardware.instance.enumerateDevices(
      type: 'videoinput',
    );
    if (devices.isEmpty) return;
    // 找到当前设备，切换到另一个
    final currentDeviceId =
        videoTrack.mediaStreamTrack.getSettings()['deviceId'] as String?;
    String? targetDeviceId;
    for (final device in devices) {
      if (device.deviceId != currentDeviceId) {
        targetDeviceId = device.deviceId;
        break;
      }
    }
    if (targetDeviceId == null && devices.isNotEmpty) {
      targetDeviceId = devices.first.deviceId;
    }
    if (targetDeviceId != null) {
      await videoTrack.switchCamera(targetDeviceId);
    }
  }

  /// 断开连接
  void disconnect() {
    try {
      _localVideoTrack.value?.stop();
      _localAudioTrack?.stop();
      _room?.removeListener(_onRoomUpdate);
      _roomEventListener?.dispose();
      _roomEventListener = null;
      _room?.disconnect();
      _room = null;
      _localParticipant = null;
      _localAudioTrack = null;
      _localVideoTrack.value = null;
      _remoteParticipantTracks.clear();
      _remoteVideoTrack.value = null;
      _remoteVideoMuted.value = false;
      _remoteAudioReady.value = false;
      _isReconnecting.value = false;
      _connectionState.value = ConnectionState.disconnected;
    } catch (e, s) {
      debug('[LiveKit] 断开连接失败: $e');
    }
  }

  /// 全量对账兜底：Room 每个 RoomEvent 后 notifyListeners 触发，
  /// 以 room.remoteParticipants 快照 reconcile（新增 upsert / 离场清退），不再覆盖写单值
  void _onRoomUpdate() {
    if (_room == null) return;

    final snapshot = _room!.remoteParticipants.values
        .map(_snapshotFromParticipant)
        .toList();
    _commitTracks(
      reconcileRemoteParticipantTracks(_remoteParticipantTracks.toList(), snapshot),
    );
  }

  @override
  void onClose() {
    disconnect();
    super.onClose();
  }
}
