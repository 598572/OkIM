import 'package:xzll_im_flutter_client/models/enum/message_status.dart';

/// 将服务端 msgStatus 整型映射为客户端 [MessageStatus]。
///
/// 撤回消息服务端回 msgStatus=5，必须显式映射为 [MessageStatus.withdraw]；
/// 否则历史 / 会话解析路径会把撤回消息当成普通未读消息渲染（显示原文，
/// 而不是撤回占位气泡）。抽成顶层纯函数以便单测覆盖。
MessageStatus mapServerMsgStatus(int msgStatus) {
  switch (msgStatus) {
    case 1:
      return MessageStatus.serverReceived;
    case 2:
      return MessageStatus.offLine;
    case 3:
      return MessageStatus.unRead;
    case 4:
      return MessageStatus.readed;
    case 5:
      return MessageStatus.withdraw;
    default:
      return MessageStatus.serverReceived;
  }
}
