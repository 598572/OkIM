import 'package:livekit_client/livekit_client.dart';

/// 远端参与者轨道快照（6.1 多参与者改造）
///
/// 群通话宫格 UI 按 identity 索引消费；单聊兼容视图（remoteVideoTrack 等）
/// 由 LiveKitService 从本列表首个条目派生，单聊链路不受影响。
class RemoteParticipantTrack {
  final String identity;

  /// 参与者昵称（LiveKit token 侧携带，可能为空）
  final String? name;

  /// 远端视频轨道（未发布/未订阅时为 null，宫格显头像占位）
  final VideoTrack? videoTrack;

  /// 远端音频轨道（未订阅时为 null）
  final AudioTrack? audioTrack;

  /// 音轨就绪 = 该成员真正入房可通话（沿用单聊 remoteAudioReady 语义）
  final bool hasAudio;

  /// 对端摄像头 publisher mute 状态（design D4：发 signal 同步订阅方）
  final bool videoMuted;

  const RemoteParticipantTrack({
    required this.identity,
    this.name,
    this.videoTrack,
    this.audioTrack,
    this.hasAudio = false,
    this.videoMuted = false,
  });

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RemoteParticipantTrack &&
        other.identity == identity &&
        other.name == name &&
        identical(other.videoTrack, videoTrack) &&
        identical(other.audioTrack, audioTrack) &&
        other.hasAudio == hasAudio &&
        other.videoMuted == videoMuted;
  }

  @override
  int get hashCode => Object.hash(
        identity,
        name,
        identity.hashCode, // track 用 identical 判等，无法稳定参与 hash
        hasAudio,
        videoMuted,
      );
}

/// 按 identity upsert：存在则原位替换，不存在则追加尾部。纯函数，不改入参。
List<RemoteParticipantTrack> upsertRemoteParticipantTrack(
  List<RemoteParticipantTrack> list,
  RemoteParticipantTrack item,
) {
  final index = list.indexWhere((e) => e.identity == item.identity);
  if (index == -1) {
    return [...list, item];
  }
  final result = List<RemoteParticipantTrack>.of(list);
  result[index] = item;
  return result;
}

/// 按 identity 移除已离场参与者。纯函数，不改入参。
List<RemoteParticipantTrack> removeRemoteParticipantTrack(
  List<RemoteParticipantTrack> list,
  String identity,
) {
  return list.where((e) => e.identity != identity).toList();
}

/// 全量对账：以快照（遍历 room.remoteParticipants 得到）为准 upsert，
/// 并清退已不在房间的 identity；已存在的保持原相对顺序，新参与者按快照顺序追加。
/// 纯函数，不改入参。
List<RemoteParticipantTrack> reconcileRemoteParticipantTracks(
  List<RemoteParticipantTrack> current,
  List<RemoteParticipantTrack> snapshot,
) {
  final result = <RemoteParticipantTrack>[];
  // 1. 现有条目按原顺序对账：还在快照里则取快照版本，否则清退
  for (final existing in current) {
    final inSnapshot = snapshot.where((e) => e.identity == existing.identity);
    if (inSnapshot.isNotEmpty) {
      result.add(inSnapshot.first);
    }
  }
  // 2. 快照新增的参与者按快照顺序追加
  for (final item in snapshot) {
    if (!result.any((e) => e.identity == item.identity)) {
      result.add(item);
    }
  }
  return result;
}
