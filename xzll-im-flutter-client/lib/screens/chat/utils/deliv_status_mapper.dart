import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_deliv_state.dart';

/// 消息送达状态 → OkDelivStatus 映射（纯函数，单测覆盖）。
///
/// 照稿 .deliv 状态机：sending 转圈 → sent 灰单勾 → read 绿双勾，
/// fail 红时钟（点击重发）。把现有 [MessageStatus] 业务码折叠到
/// 基座组件的四个视觉态。
OkDelivStatus mapMessageStatusToDeliv(MessageStatus status) {
  switch (status) {
    case MessageStatus.sending:
      return OkDelivStatus.sending;
    case MessageStatus.fail:
      return OkDelivStatus.failed;
    case MessageStatus.readed:
      return OkDelivStatus.read;
    case MessageStatus.serverReceived:
    case MessageStatus.offLine:
    case MessageStatus.unRead:
    case MessageStatus.withdraw:
      return OkDelivStatus.sent;
  }
}
