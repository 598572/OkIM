/// 通话邀请消息模型（来自Protobuf信令）
class CallOfferMessage {
  final int sessionId;
  final int from;
  final int to;
  final int callType; // 1=视频, 2=语音
  final String roomName;
  final String? fromUserName;
  final String? fromUserAvatar;
  final int time;

  /// 群通话群组ID（c2c 来电时为 null；来自 CallPush proto optional groupId）
  final String? groupId;

  /// 通话场景：1=c2c 单聊, 2=group 群聊（来自 CallPush proto optional scene；c2c 不下发时默认 1）
  final int scene;

  /// 群名称（群通话来电页展示；c2c 时为 null）
  final String? groupName;

  /// 被邀请人数（群通话来电页展示；c2c 时为 null）
  final int? inviteeCount;

  CallOfferMessage({
    required this.sessionId,
    required this.from,
    required this.to,
    required this.callType,
    required this.roomName,
    this.fromUserName,
    this.fromUserAvatar,
    required this.time,
    this.groupId,
    this.scene = 1,
    this.groupName,
    this.inviteeCount,
  });

  bool get isVideo => callType == 1;

  /// 是否为群通话来电（groupId 非空且 scene==2；c2c 推送不下发这两字段）
  bool get isGroupCall =>
      groupId != null && groupId!.isNotEmpty && scene == 2;
}
