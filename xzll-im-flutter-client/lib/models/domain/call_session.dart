import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';

/// 通话会话模型
class CallSession {
  final String callId;
  final String callerId;
  final String calleeId;
  final String? roomName;
  final int mediaType; // 1=视频, 2=语音
  final int status; // 0=呼叫中, 1=通话中, 2=已结束, 3=无人接听, 4=已拒绝
  final DateTime? startTime;
  final DateTime? endTime;
  final int? duration;
  final DateTime createTime;

  /// 群通话群组ID（c2c 时为 null）
  final String? groupId;

  /// 通话场景：1=c2c 单聊, 2=group 群聊（c2c 旧响应缺失时为 null）
  final int? scene;

  /// 群通话被邀请成员ID列表（服务端响应可选，c2c 时为 null）
  final List<String>? memberIds;

  CallSession({
    required this.callId,
    required this.callerId,
    required this.calleeId,
    this.roomName,
    required this.mediaType,
    required this.status,
    this.startTime,
    this.endTime,
    this.duration,
    required this.createTime,
    this.groupId,
    this.scene,
    this.memberIds,
  });

  factory CallSession.fromJson(Map<String, dynamic> json) {
    return CallSession(
      callId: json['callId'] as String,
      callerId: json['callerId'] as String,
      // 群通话无单一被叫，服务端 calleeId 可为 null/缺失 → 兜底空串
      calleeId: json['calleeId'] as String? ?? '',
      roomName: json['roomName'] as String?,
      mediaType: json['mediaType'] as int,
      status: json['status'] as int,
      startTime: json['startTime'] != null
          ? DateTime.parse(json['startTime'] as String)
          : null,
      endTime: json['endTime'] != null
          ? DateTime.parse(json['endTime'] as String)
          : null,
      duration: json['duration'] as int?,
      createTime: json['createTime'] != null
          ? DateTime.parse(json['createTime'] as String)
          : DateTime.fromMillisecondsSinceEpoch(0), // null 兜底，防 cast 崩溃（REQ-FIX-007）
      groupId: json['groupId'] as String?,
      scene: json['scene'] as int?,
      memberIds: (json['memberIds'] as List?)
          ?.map((e) => e.toString())
          .toList(),
    );
  }

  /// 是否为群通话场景（scene=2）
  bool get isGroupScene => scene == 2;

  /// 群通话 CALL_MSG（payload 含 groupId）→ 通话记录（feat-call-group 8.2）
  ///
  /// 背景：/history REST 按 callerId/calleeId 过滤，群通话 calleeId=null，
  /// 被邀成员查不到自己的群通话 → 从本地群消息侧补齐通话历史/未接红点数据源。
  /// 非群通话消息（payload 无 groupId）或 payload 无法解析 → 返回 null。
  static CallSession? fromGroupCallMessage(ChatMessage msg) {
    final payload = CallPayload.tryParse(msg.content);
    if (payload == null || !payload.isGroup) return null;
    return CallSession(
      // callId 是与 REST 记录去重的键；缺失兜底 msgId 防重复进列表
      callId: payload.callId.isNotEmpty ? payload.callId : msg.msgId,
      callerId: payload.callerId ?? msg.fromUserId,
      calleeId: '', // 群通话无单一被叫
      roomName: null,
      mediaType: payload.mediaType > 0 ? payload.mediaType : 1,
      status: payload.status,
      startTime: null,
      endTime: null,
      duration: payload.duration,
      createTime: msg.timestamp,
      groupId: payload.groupId,
      scene: 2,
    );
  }

  /// 是否为视频通话
  bool get isVideo => mediaType == 1;

  /// 是否正在呼叫中
  bool get isRinging => status == 0;

  /// 是否通话中
  bool get isInCall => status == 1;

  /// 是否已结束
  bool get isEnded => status == 2;
}
