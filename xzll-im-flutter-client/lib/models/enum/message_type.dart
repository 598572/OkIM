import 'dart:convert';
import 'package:get/get.dart';
import 'package:json_annotation/json_annotation.dart';

/// 消息类型枚举 - 与后端 MsgFormatEnum 完全对齐
/// 后端文件: im-common/.../constant/MsgFormatEnum.java
///
/// code 映射:
///   1=TEXT, 2=VOICE, 3=LOCATION, 4=IMAGE, 5=VIDEO,
///   6=FILE, 7=EMOJI, 8=LINK, 9=SYSTEM, 10=RECALL
@JsonEnum(valueField: "code")
enum MessageType {
  unknown(0, "未知消息"),
  text(1, "[文本]"),        // TEXT_MSG    = 1
  voice(2, "[语音]"),       // VOICE_MSG   = 2
  location(3, "[位置]"),    // LOCATION_MSG= 3
  image(4, "[图片]"),       // IMAGE_MSG   = 4
  video(5, "[视频]"),       // VIDEO_MSG   = 5
  file(6, "[文件]"),        // FILE_MSG    = 6
  emoji(7, "[表情]"),       // EMOJI_MSG   = 7
  link(8, "[链接]"),        // LINK_MSG    = 8
  system(9, "[系统消息]"),       // SYSTEM_MSG       = 9
  recall(10, "[撤回消息]"),      // RECALL_MSG       = 10
  mergeForward(11, "[聊天记录]"), // MERGE_FORWARD    = 11
  call(12, "[通话]");             // CALL_MSG          = 12

  final int code;
  final String desc;

  const MessageType(this.code, this.desc);

  static MessageType fromCode(int code) {
    return MessageType.values.firstWhere((e) => e.code == code, orElse: () => MessageType.unknown);
  }

  /// 获取会话列表摘要文字
  static String getSummary(int msgFormat, {String? content}) {
    final type = MessageType.fromCode(msgFormat);
    switch (type) {
      case MessageType.text:
        return content ?? '';
      case MessageType.image:
        return '[图片]'.tr;
      case MessageType.voice:
        return '[语音]'.tr;
      case MessageType.video:
        return '[视频]'.tr;
      case MessageType.file:
        return '[文件]'.tr;
      case MessageType.location:
        return '[位置]'.tr;
      case MessageType.emoji:
        return '[表情]'.tr;
      case MessageType.link:
        return '[链接]'.tr;
      case MessageType.system:
        return '[系统消息]'.tr;
      case MessageType.recall:
        return '[撤回了一条消息]'.tr;
      case MessageType.mergeForward:
        return '[聊天记录]'.tr;
      case MessageType.call:
        return getCallSummary(content);
      default:
        return '[消息]'.tr;
    }
  }

  /// 通话消息文案（按 status/duration/reason 渲染，feat-call-c2c-experience）
  /// payload: {callId,status,duration,mediaType,callerId,calleeId,groupId?,endTime,reason?}
  /// status: 2=已结束, 3=无人接听, 4=已拒绝；reason: 1=手动拒绝, 2=忙线, 3=超时
  /// 群通话（payload 含 groupId）加「群通话」前缀（feat-call-group 8.1）：
  /// 「群通话 MM:SS」「群通话未接来电」等
  static String getCallSummary(String? content) {
    final payload = CallPayload.tryParse(content);
    if (payload == null) return '[通话]'.tr;
    final isGroup = payload.isGroup;
    switch (payload.status) {
      case 3:
        return isGroup ? '群通话未接来电'.tr : '未接来电'.tr;
      case 4:
        if (isGroup) {
          return payload.reason == 2 ? '群通话对方忙'.tr : '群通话已拒绝'.tr;
        }
        return payload.reason == 2 ? '对方忙'.tr : '已拒绝'.tr;
      case 2:
        if (payload.duration > 0) {
          final dur = _formatCallDuration(payload.duration);
          return isGroup
              ? '群通话 @dur'.trParams({'dur': dur})
              : '通话 @dur'.trParams({'dur': dur});
        }
        return isGroup ? '群通话已取消'.tr : '已取消'.tr;
      default:
        return isGroup ? '群通话'.tr : '通话'.tr;
    }
  }

  static String _formatCallDuration(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}

/// 通话消息 payload 解析结果（c2c/群通话共用，feat-call-group 8.1/8.2）
///
/// 服务端 buildCallPayload：{callId,status,duration,mediaType,callerId,calleeId,groupId?,endTime,reason?}
/// 群通话带 groupId（c2c 不写该字段），据此区分群通话场景。
class CallPayload {
  final String callId;
  final int status; // 0=呼叫中 1=通话中 2=已结束 3=无人接听 4=已拒绝（缺失兜底 -1）
  final int duration; // 秒
  final int mediaType; // 1=视频 2=语音
  final String? groupId; // 群通话才有（c2c 为 null）
  final String? callerId;
  final String? calleeId; // 群通话无单一被叫（null）
  final int reason; // 1=手动拒绝 2=忙线 3=超时（缺失兜底 0）

  const CallPayload({
    required this.callId,
    required this.status,
    required this.duration,
    required this.mediaType,
    required this.groupId,
    required this.callerId,
    required this.calleeId,
    required this.reason,
  });

  /// 是否群通话（groupId 非空即群通话）
  bool get isGroup => groupId != null && groupId!.isNotEmpty;

  /// 解析 CALL_MSG content；null/空串/非法 JSON/非对象 JSON → null（脏数据由调用方跳过）
  static CallPayload? tryParse(String? content) {
    if (content == null || content.isEmpty) return null;
    try {
      final data = jsonDecode(content);
      if (data is! Map<String, dynamic>) return null;
      return CallPayload(
        callId: data['callId']?.toString() ?? '',
        status: _toInt(data['status'], -1),
        duration: _toInt(data['duration'], 0),
        mediaType: _toInt(data['mediaType'], 1),
        groupId: _toStr(data['groupId']),
        callerId: _toStr(data['callerId']),
        calleeId: _toStr(data['calleeId']),
        reason: _toInt(data['reason'], 0),
      );
    } catch (_) {
      return null;
    }
  }

  static int _toInt(dynamic v, int def) {
    if (v == null) return def;
    if (v is int) return v;
    return int.tryParse(v.toString()) ?? def;
  }

  static String? _toStr(dynamic v) {
    final s = v?.toString();
    return (s == null || s.isEmpty) ? null : s;
  }
}
