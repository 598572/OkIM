import 'package:xzll_im_flutter_client/models/enum/message_status.dart';

///消息状态变化时的数据模型
///
/// 双轨制支持：
/// - messageId: 可以是 clientMsgId 或 serverMsgId（用于查找消息）
/// - serverMsgId: 可选，收到 SERVER_ACK 时会携带此字段（用于更新消息的 serverMsgId）
/// - code: 可选业务码，透传服务端 ImProtoResponse.code。仅群发失败链路
///   （GROUP_SEND code≠1，如 -5=MUTED 被禁言）会带值；其余链路为 null。
///   客户端可据此区分"被禁言 fail"与普通 fail。
class MessageStatusChangedModel {
  final String messageId;
  final MessageStatus messageStatus;
  final String? serverMsgId; // ✅ 新增：用于更新消息的 serverMsgId
  final int? code; // ✅ 业务码透传（feat-group-permissions：-5=被禁言）

  MessageStatusChangedModel({
    required this.messageId,
    required this.messageStatus,
    this.serverMsgId, // 可选字段
    this.code, // 可选业务码
  });
}
