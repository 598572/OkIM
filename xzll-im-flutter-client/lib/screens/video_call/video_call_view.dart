import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:xzll_im_flutter_client/models/domain/remote_participant_track.dart';
import 'package:xzll_im_flutter_client/services/livekit_service.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'package:xzll_im_flutter_client/widgets/reconnecting_overlay.dart';
import 'video_call_controller.dart';

class VideoCallView extends GetView<VideoCallController> {
  const VideoCallView({super.key});

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          controller.hangUp();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          // 任务8.2（feat-call-robustness-quality）：三布局统一叠加「重连中」遮罩
          child: Stack(
            children: [
              // feat-call-group 6.3：群通话（scene=2）走宫格布局；单聊保持 1v1 布局不动
              controller.isGroupCall
                  ? _buildGroupCallLayout()
                  : controller.isAudioOnly
                      ? _buildAudioCallLayout()
                      : _buildVideoCallLayout(),
              ReconnectingOverlay(
                isReconnecting: LiveKitService.to.isReconnecting,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ==================== 群通话布局（feat-call-group 6.3） ====================

  /// 群通话布局：顶部群名/计时 + 宫格（本地一格 + 远端每人一格）+ 底部控制栏。
  /// 视频/语音共用宫格（语音无视频轨，格子显示头像昵称占位）。
  Widget _buildGroupCallLayout() {
    return Column(
      children: [
        _buildGroupTopBar(),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              _buildGroupGrid(),
              _buildEnlargedOverlay(),
            ],
          ),
        ),
        controller.isAudioOnly ? _buildGroupAudioControls() : _buildGroupVideoControls(),
      ],
    );
  }

  /// 群通话顶部栏：群名 + 在线人数/计时
  Widget _buildGroupTopBar() {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  controller.groupName.isNotEmpty ? controller.groupName : '群通话'.tr,
                  style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600),
                ),
                SizedBox(height: 4),
                Obx(() {
                  final memberCount = 1 + LiveKitService.to.remoteParticipantTracks.length;
                  return Text(
                    !controller.isConnected
                        ? '正在连接...（@count 人）'.trParams({'count': '$memberCount'})
                        : (controller.isTalking
                            ? '@duration · @count 人在通话'.trParams({
                                'duration': controller.formattedDuration,
                                'count': '$memberCount',
                              })
                            : '等待成员加入...（@count 人）'.trParams({'count': '$memberCount'})),
                    style: TextStyle(color: Colors.white70, fontSize: 14),
                  );
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 群通话宫格：2 列自适应，本地画面占一格 + 远端参与者每人一格。
  /// 参与者进出由 LiveKitService.remoteParticipantTracks（事件级回调维护）驱动。
  Widget _buildGroupGrid() {
    return Obx(() {
      final remoteTracks = LiveKitService.to.remoteParticipantTracks;
      // 必须在 build 主体读取(而非 itemBuilder):Obx 只订阅 build 同步执行期间的 Rx,
      // GridView 的 itemBuilder 是惰性回调,其中读取的 localVideoTrack 不会被订阅——
      // 最后加入者的 camera track 在最后一次 remoteTracks 变化后才 ready,若无此读取,
      // 本地画面格永远停在黑占位(取证 runId feat-call-group-01 发现)
      final localTrack = LiveKitService.to.localVideoTrack.value;
      return GridView.builder(
        padding: const EdgeInsets.all(8),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 0.9,
        ),
        itemCount: 1 + remoteTracks.length,
        itemBuilder: (context, index) {
          // 第一格固定为本地画面，远端按 identity 顺序排列
          return index == 0
              ? _buildLocalGridCell(localTrack)
              : _buildRemoteGridCell(remoteTracks[index - 1]);
        },
      );
    });
  }

  /// 全屏放大浮层：点击宫格格子后全屏展示该参与者，再点还原宫格
  Widget _buildEnlargedOverlay() {
    return Obx(() {
      final identity = controller.enlargedIdentity.value;
      if (identity == null) return const SizedBox.shrink();
      // remoteParticipantTracks 在 Obx build 主体读取（订阅参与者进出，离场自动回宫格）
      final tracks = LiveKitService.to.remoteParticipantTracks;
      final localTrack = LiveKitService.to.localVideoTrack.value;
      Widget content;
      String label;
      if (identity == '__local__') {
        label = '我'.tr;
        final cameraOff = controller.isCameraOff || localTrack == null;
        content = cameraOff
            ? Center(
                child: Icon(Icons.videocam_off, color: Colors.white38, size: 56))
            : VideoTrackRenderer(
                localTrack,
                fit: VideoViewFit.cover,
                mirrorMode: controller.isFrontCamera
                    ? VideoViewMirrorMode.mirror
                    : VideoViewMirrorMode.off,
              );
      } else {
        final participant = tracks.where((t) => t.identity == identity).firstOrNull;
        if (participant == null) return const SizedBox.shrink();
        label = _participantLabel(participant);
        final showVideo = participant.videoTrack != null && !participant.videoMuted;
        content = showVideo
            ? VideoTrackRenderer(participant.videoTrack!, fit: VideoViewFit.cover)
            : Center(
                // ch7w CH7W-015：占位从人形图标升级为 OkAvatar 字母兜底
                // CH7W-065：80 就近归档 xxl（任务卡标注 40/l 与实际 80 不符，按映射归 xxl）
                child: OkAvatar(name: label, size: OkAvatarSize.xxl),
              );
      }
      return GestureDetector(
        onTap: () => controller.toggleEnlarge(identity),
        child: Container(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              content,
              Positioned(
                left: 12,
                bottom: 10,
                child: _buildGridCellLabel(label),
              ),
              const Positioned(
                right: 12,
                top: 10,
                child: Icon(Icons.fullscreen_exit, color: Colors.white38, size: 22),
              ),
            ],
          ),
        ),
      );
    });
  }

  /// 本地画面格子（无视频轨/摄像头关闭时显示占位）
  Widget _buildLocalGridCell(localTrack) {
    final cameraOff = controller.isCameraOff || localTrack == null;
    return GestureDetector(
      onTap: () => controller.toggleEnlarge('__local__'),
      child: Container(
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white24, width: 1),
      ),
      clipBehavior: Clip.hardEdge,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (!cameraOff)
            VideoTrackRenderer(
              localTrack,
              fit: VideoViewFit.cover,
              mirrorMode: controller.isFrontCamera
                  ? VideoViewMirrorMode.mirror
                  : VideoViewMirrorMode.off,
            )
          else
            Center(
              child: Icon(
                controller.isAudioOnly ? Icons.person : Icons.videocam_off,
                color: Colors.white38,
                size: 40,
              ),
            ),
          Positioned(left: 8, bottom: 6, child: _buildGridCellLabel('我'.tr)),
        ],
      ),
      ),
    );
  }

  /// 远端参与者格子（feat-call-group：关闭摄像头/无视频轨 → 黑底+昵称占位，不保留冻帧）
  Widget _buildRemoteGridCell(RemoteParticipantTrack participant) {
    final showVideo = participant.videoTrack != null && !participant.videoMuted;
    final label = _participantLabel(participant);
    return GestureDetector(
      onTap: () => controller.toggleEnlarge(participant.identity),
      child: Container(
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white24, width: 1),
      ),
      clipBehavior: Clip.hardEdge,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (showVideo)
            VideoTrackRenderer(
              participant.videoTrack!,
              fit: VideoViewFit.cover,
            )
          else
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // ch7w CH7W-015：占位从人形图标升级为 OkAvatar 昵称字母兜底
                  OkAvatar(name: label, size: OkAvatarSize.xl),
                  const SizedBox(height: 8),
                  Text(
                    label,
                    style: TextStyle(color: Colors.white70, fontSize: 13),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          Positioned(left: 8, bottom: 6, child: _buildGridCellLabel(label)),
        ],
      ),
      ),
    );
  }

  /// 格子左下角昵称标签
  Widget _buildGridCellLabel(String label) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(color: Colors.white70, fontSize: 12),
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  /// 参与者展示昵称：LiveKit name 缺省回退 identity
  String _participantLabel(RemoteParticipantTrack participant) {
    final name = participant.name;
    return (name != null && name.isNotEmpty) ? name : participant.identity;
  }

  /// 群通话视频控制栏（Column 布局，不能复用单聊的 Positioned 版本）
  Widget _buildGroupVideoControls() {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 40, vertical: 30),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _buildControlButton(
            icon: Obx(() => Icon(
              controller.isMuted ? Icons.mic_off : Icons.mic,
              color: controller.isMuted ? Colors.red : Colors.white,
              size: 28,
            )),
            label: controller.isMuted ? '取消静音'.tr : '静音'.tr,
            onTap: controller.toggleMute,
          ),
          _buildHangUpButton(),
          _buildControlButton(
            icon: Obx(() => Icon(
              controller.isCameraOff ? Icons.videocam_off : Icons.videocam,
              color: controller.isCameraOff ? Colors.red : Colors.white,
              size: 28,
            )),
            label: controller.isCameraOff ? '打开摄像头'.tr : '关闭摄像头'.tr,
            onTap: controller.toggleCamera,
          ),
          _buildControlButton(
            icon: Icon(Icons.flip_camera_ios, color: Colors.white, size: 28),
            label: '翻转'.tr,
            onTap: controller.switchCamera,
          ),
          // 增补：主持人通话中追加邀请（specs「通话中追加邀请」）；非发起人不显示
          if (controller.isCaller)
            _buildControlButton(
              icon: Icon(Icons.person_add_alt_1, color: Colors.white, size: 28),
              label: '邀请'.tr,
              onTap: controller.inviteMore,
            ),
        ],
      ),
    );
  }

  /// 群通话语音控制栏（Column 布局，不能复用单聊的 Positioned 版本）
  Widget _buildGroupAudioControls() {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 40, vertical: 30),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _buildControlButton(
            icon: Obx(() => Icon(
              controller.isMuted ? Icons.mic_off : Icons.mic,
              color: controller.isMuted ? Colors.red : Colors.white,
              size: 28,
            )),
            label: controller.isMuted ? '取消静音'.tr : '静音'.tr,
            onTap: controller.toggleMute,
          ),
          _buildHangUpButton(),
          _buildControlButton(
            icon: Obx(() => Icon(
              controller.isSpeakerOn ? Icons.volume_up : Icons.volume_off,
              color: controller.isSpeakerOn ? Colors.white : Colors.white54,
              size: 28,
            )),
            label: controller.isSpeakerOn ? '扬声器'.tr : '听筒'.tr,
            onTap: controller.toggleSpeaker,
          ),
          // 增补：主持人通话中追加邀请（specs「通话中追加邀请」）；非发起人不显示
          if (controller.isCaller)
            _buildControlButton(
              icon: Icon(Icons.person_add_alt_1, color: Colors.white, size: 28),
              label: '邀请'.tr,
              onTap: controller.inviteMore,
            ),
        ],
      ),
    );
  }

  /// 视频通话布局
  Widget _buildVideoCallLayout() {
    return Stack(
      children: [
        _buildRemoteVideo(),
        _buildLocalVideo(),
        _buildTopBar(),
        _buildVideoBottomControls(),
      ],
    );
  }

  /// 语音通话布局（照稿 s-call .call-root：深绿渐变 + 两团径向光斑 +
  /// 96 头像带阴影 + 计时器 + 三圆按钮 + 「对方正在响铃」胶囊；仅视觉层）
  Widget _buildAudioCallLayout() {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment(-0.4, -0.4),
          end: Alignment(0.5, 0.8),
          colors: [Color(0xFF072614), Color(0xFF0A3723), Color(0xFF072918)],
          stops: [0.0, 0.48, 1.0],
        ),
      ),
      child: Stack(
        children: [
          // 两团径向光斑（照稿 .bub/.bub2）
          Positioned(
            bottom: -90,
            right: -80,
            child: _glow(230, 0.28),
          ),
          Positioned(
            top: -60,
            left: -70,
            child: _glow(200, 0.16),
          ),
          Column(
            children: [
              SizedBox(height: 80),
              // 头像（96 + 绿色光晕阴影；ch7w CH7W-015：OkAvatar 渲染对端头像，
              // 未传 remoteAvatar 时昵称字母兜底）
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF0A3723),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF07C160).withOpacity(0.35),
                      blurRadius: 34,
                      spreadRadius: 6,
                    ),
                  ],
                  border: Border.all(color: Colors.white24, width: 1),
                ),
                child: OkAvatar(
                  name: controller.remoteUserName,
                  imageUrl: controller.remoteAvatar.isNotEmpty
                      ? controller.remoteAvatar
                      : null,
                  size: OkAvatarSize.hero,
                ),
              ),
              SizedBox(height: 24),
              Text(
                controller.remoteUserName,
                style: TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w600),
              ),
              SizedBox(height: 12),
              // 状态胶囊（照稿 call-hint：响铃中 → 接通计时）
              Obx(() => Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      // ch7w CH7W-035：主叫未接通状态文案统一「等待对方接听…」
                      // （原「对方正在响铃…」仅主叫端语义正确，被叫端已接听不显示此态）
                      !controller.isConnected
                          ? '等待对方接听…'.tr
                          : (controller.isCaller && !controller.isTalking
                              ? '等待对方接听…'.tr
                              : controller.formattedDuration),
                      style: const TextStyle(color: Colors.white70, fontSize: 14),
                    ),
                  )),
              Spacer(),
              _buildAudioBottomControls(),
              SizedBox(height: 60),
            ],
          ),
        ],
      ),
    );
  }

  /// 径向光斑（照稿 radial-gradient(circle, rgba(7,193,96,x), transparent)）
  Widget _glow(double size, double opacity) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              Color(0xFF07C160).withOpacity(opacity),
              Color(0xFF07C160).withOpacity(0),
            ],
            stops: const [0.0, 0.65],
          ),
        ),
      ),
    );
  }

  /// 远端视频（全屏）
  Widget _buildRemoteVideo() {
    return Obx(() {
      final remoteTrack = LiveKitService.to.remoteVideoTrack.value;
      final remoteMuted = LiveKitService.to.remoteVideoMuted.value;
      // 对端关闭摄像头（publisher muted）或无轨道 → 显黑屏占位，不保留冻帧（design D4）
      if (remoteTrack != null && remoteTrack is VideoTrack && !remoteMuted) {
        return Positioned.fill(
          child: VideoTrackRenderer(
            remoteTrack as VideoTrack,
            fit: VideoViewFit.cover,
          ),
        );
      }
      return Positioned.fill(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // ch7w CH7W-015：远端无视频轨/关摄像头时 OkAvatar 渲染对端头像
              //（来电页已有头像，接通后不再丢失；未传时字母兜底）
              OkAvatar(
                name: controller.remoteUserName,
                imageUrl: controller.remoteAvatar.isNotEmpty
                    ? controller.remoteAvatar
                    : null,
                size: OkAvatarSize.hero,
              ),
              const SizedBox(height: 16),
              Text(
                controller.remoteUserName,
                style: TextStyle(color: Colors.white, fontSize: 18),
              ),
            ],
          ),
        ),
      );
    });
  }

  /// 本端视频（画中画小窗口）
  Widget _buildLocalVideo() {
    return Positioned(
      top: 80,
      right: 16,
      child: Obx(() {
        final localTrack = LiveKitService.to.localVideoTrack.value;
        return Container(
          width: 120,
          height: 180,
          decoration: BoxDecoration(
            color: Colors.grey[900],
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white24, width: 1),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: (localTrack != null && !controller.isCameraOff)
                ? VideoTrackRenderer(
                    localTrack,
                    fit: VideoViewFit.cover,
                    mirrorMode: controller.isFrontCamera
                        ? VideoViewMirrorMode.mirror
                        : VideoViewMirrorMode.off,
                  )
                : Center(
                    child: Icon(Icons.videocam_off, color: Colors.white38),
                  ),
          ),
        );
      }),
    );
  }

  /// 顶部信息栏
  Widget _buildTopBar() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.black54, Colors.transparent],
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    controller.remoteUserName,
                    style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                  SizedBox(height: 4),
                  Obx(() => Text(
                        // ch7w CH7W-035：与语音页状态文案统一「等待对方接听…」
                        // （原「正在连接.../拨号中...」与语音页「对方正在响铃…」不一致）
                        !controller.isConnected
                            ? '等待对方接听…'.tr
                            : (controller.isCaller && !controller.isTalking
                                ? '等待对方接听…'.tr
                                : controller.formattedDuration),
                        style: TextStyle(color: Colors.white70, fontSize: 14),
                      )),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 视频通话底部控制栏
  Widget _buildVideoBottomControls() {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 40, vertical: 30),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Colors.black87, Colors.transparent],
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _buildControlButton(
              icon: Obx(() => Icon(
                controller.isMuted ? Icons.mic_off : Icons.mic,
                color: controller.isMuted ? Colors.red : Colors.white,
                size: 28,
              )),
              label: controller.isMuted ? '取消静音'.tr : '静音'.tr,
              onTap: controller.toggleMute,
            ),
            _buildHangUpButton(),
            _buildControlButton(
              icon: Obx(() => Icon(
                controller.isCameraOff ? Icons.videocam_off : Icons.videocam,
                color: controller.isCameraOff ? Colors.red : Colors.white,
                size: 28,
              )),
              label: controller.isCameraOff ? '打开摄像头'.tr : '关闭摄像头'.tr,
              onTap: controller.toggleCamera,
            ),
            _buildControlButton(
              icon: Icon(Icons.flip_camera_ios, color: Colors.white, size: 28),
              label: '翻转'.tr,
              onTap: controller.switchCamera,
            ),
          ],
        ),
      ),
    );
  }

  /// 语音通话底部控制栏（照稿 .call-actions/.call-act：三圆按钮态，仅视觉层）
  Widget _buildAudioBottomControls() {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 40),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _audioRoundButton(
            icon: Obx(() => Icon(
              controller.isMuted ? Icons.mic_off : Icons.mic,
              color: Colors.white,
              size: 24,
            )),
            active: controller.isMuted,
            onTap: controller.toggleMute,
          ),
          _audioRoundButton(
            icon: const Icon(Icons.call_end, color: Colors.white, size: 28),
            hang: true,
            onTap: controller.hangUp,
          ),
          _audioRoundButton(
            icon: Obx(() => Icon(
              controller.isSpeakerOn ? Icons.volume_up : Icons.volume_off,
              color: Colors.white,
              size: 24,
            )),
            active: controller.isSpeakerOn,
            onTap: controller.toggleSpeaker,
          ),
        ],
      ),
    );
  }

  /// 语音通话圆按钮（照稿 .call-act：54 圆、激活态主色底；挂断 60 红底）
  Widget _audioRoundButton({
    required Widget icon,
    bool active = false,
    bool hang = false,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: hang ? 60 : 54,
        height: hang ? 60 : 54,
        decoration: BoxDecoration(
          color: hang
              ? const Color(0xFFFA5151)
              : (active ? const Color(0xFF07C160) : Colors.white.withOpacity(0.16)),
          shape: BoxShape.circle,
        ),
        child: Center(child: icon),
      ),
    );
  }

  /// 普通控制按钮
  Widget _buildControlButton({
    required Widget icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: Colors.white24,
              shape: BoxShape.circle,
            ),
            child: Center(child: icon),
          ),
          SizedBox(height: 8),
          Text(label, style: TextStyle(color: Colors.white70, fontSize: 12)),
        ],
      ),
    );
  }

  /// 挂断按钮
  Widget _buildHangUpButton() {
    return GestureDetector(
      onTap: controller.hangUp,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              color: Colors.red,
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Icon(Icons.call_end, color: Colors.white, size: 30),
            ),
          ),
          SizedBox(height: 8),
          Text('挂断'.tr, style: TextStyle(color: Colors.white70, fontSize: 12)),
        ],
      ),
    );
  }
}
