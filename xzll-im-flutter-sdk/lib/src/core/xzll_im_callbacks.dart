import 'dart:typed_data';
import 'package:xzll_im_sdk/src/models/xzll_im_message.dart';
import 'package:xzll_im_sdk/src/models/xzll_im_user.dart';
import 'package:xzll_im_sdk/protos/generated/im_message.pb.dart';

/// 连接状态枚举
enum XZLLConnectionStatus {
  disconnected, // 未连接
  connecting,   // 连接中
  connected,    // 已连接
  reconnecting, // 重连中
}

/// 输入状态类型
enum XZLLTypingType {
  typing,   // 正在输入文字
  recording, // 正在录制语音
}

/// 连接回调
typedef XZLLConnectCallback = void Function(
  bool success, {
  String? errorMsg,
});

/// 消息发送回调
typedef XZLLMessageSendCallback = void Function(
  bool success, {
  String? clientMsgId,
  String? serverMsgId,
  String? content,
  String? errorMsg,
});

/// 消息接收监听
typedef XZLLMessageListener = void Function(XZLLIMMessage message);

/// 消息状态变化监听
///
/// - [messageId] clientMsgId 或 serverMsgId（用于查找消息）。
/// - [status] XZLLMessageStatus.code（如 1=serverReceived, -1=sendFailed）。
/// - [serverMsgId] 可选，收到 ACK 时携带（用于回填 server msgId）。
/// - [code] 可选业务码：透传服务端 ImProtoResponse.code。仅群发失败链路
///   （GROUP_SEND code≠1 → _markMessageFailed）会带值，例如 -5（MUTED，被禁言）；
///   其余链路为 null。客户端可据此区分"被禁言 fail"与普通 fail。
/// 第四参为可选位置参：SDK 内部以 3 参 `_messageStatusListener?.call(a,b,c)`
/// 调用旧链路时其值缺省为 null（运行时向后兼容）；监听器实现需声明匹配签名。
typedef XZLLMessageStatusListener = void Function(
  String messageId,
  int status,
  String? serverMsgId, [
  int? code,
]);

/// 输入状态监听
typedef XZLLTypingStatusListener = void Function(
  String fromUserId,
  XZLLTypingType typingType,
);

/// 会话更新监听
typedef XZLLConversationListener = void Function(
  XZLLIMUser conversation,
);

/// 好友请求监听
typedef XZLLFriendRequestListener = void Function(
  String requestId,
  String fromUserId,
  String fromUserName,
  String? requestMessage,
);

/// 好友请求推送监听
typedef XZLLFriendRequestPushListener = void Function(FriendRequestPush push);

/// 好友响应推送监听
typedef XZLLFriendResponsePushListener = void Function(FriendResponsePush push);

/// 好友在线状态推送监听
typedef XZLLFriendPresenceListener = void Function(
  String fromUserId,
  bool online,
);

/// 已读回执监听
typedef XZLLReadReceiptListener = void Function(
  String chatId,
  String fromUserId,
  String lastReadMsgId,
  int chatType,
);

/// 消息撤回通知回调
typedef XZLLMessageWithdrawnListener = void Function(
  String chatId,
  String msgId,
);

/// 群聊撤回结果回调（仅请求方收到，且仅在服务端拒绝时触发）
/// GROUP_WITHDRAW 的服务端响应靠 ImProtoResponse.code 区分语义：
/// 失败响应 payload 为空、不带 msgId，故失败时 [msgId] 由 SDK 据发包时挂起的
/// msgId 回填（可能为空串，表示 SDK 侧已无可关联项）。
/// 成功不由此回调上送——成功 ack(code=0,payload 空)仅记日志，真正的生效确认走
/// 全员广播 push（经 _messageStatusListener 的 withdraw 态）。故 [success] 实现
/// 上恒为 false，保留参数是为语义清晰与未来扩展（如服务端新增部分成功）。
/// - [msgId] 被撤回消息的服务端 msgId
/// - [success] 恒为 false（仅失败时回调）
/// - [reason] 失败原因（非空）
typedef XZLLGroupWithdrawResultListener = void Function(
  String msgId,
  bool success,
  String reason,
);

/// Token刷新回调
typedef XZLLTokenRefreshCallback = void Function(
  bool success, {
  String? newToken,
  String? newRefreshToken,
  String? errorMsg,
});

/// 查询回调
typedef XZLLQueryCallback<T> = void Function(
  bool success,
  T? data, {
  String? errorMsg,
});

/// 通话信令监听
typedef XZLLCallSignalingListener = void Function(
  MsgType type,
  Uint8List payload,
);
