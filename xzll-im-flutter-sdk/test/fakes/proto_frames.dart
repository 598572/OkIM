import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:xzll_im_sdk/protos/generated/im_message.pb.dart';
import 'package:xzll_im_sdk/src/utils/proto_converter_util.dart';

// 用 SDK 已生成的 Pb 类 + ProtoConverterUtil 构造"假服务端字节"，
// 走与生产完全相同的 decode 路径（ImProtoResponse.fromBuffer → XxxPush.fromBuffer）。

/// 单聊发送/送达/已读 ACK（type=C2C_ACK → _handleAckMessage）。
/// status：1=serverReceived，3=送达(unRead)，4=已读。
Uint8List c2cAck({
  required String clientMsgId,
  int status = 1,
  String msgId = '1001',
}) {
  final ack = C2CAckReq(
    clientMsgId: ProtoConverterUtil.uuidStringToBytes(clientMsgId),
    msgId: ProtoConverterUtil.snowflakeStringToInt64(msgId),
    status: status,
  );
  return ImProtoResponse(type: MsgType.C2C_ACK, payload: ack.writeToBuffer())
      .writeToBuffer();
}

/// 单聊消息推送（type=C2C_MSG_PUSH → _handlePushMsg）。
Uint8List c2cPush({
  required String msgId,
  required String from,
  required String to,
  String content = 'hi',
  int format = 1,
  String? clientMsgId,
}) {
  final push = C2CMsgPush(
    clientMsgId: ProtoConverterUtil.uuidStringToBytes(clientMsgId ?? ''),
    msgId: ProtoConverterUtil.snowflakeStringToInt64(msgId),
    from: ProtoConverterUtil.snowflakeStringToInt64(from),
    to: ProtoConverterUtil.snowflakeStringToInt64(to),
    content: content,
    format: format,
    time: Int64(DateTime.now().millisecondsSinceEpoch),
  );
  return ImProtoResponse(
          type: MsgType.C2C_MSG_PUSH, payload: push.writeToBuffer())
      .writeToBuffer();
}

/// 群聊发送 ACK（type=GROUP_SEND, code → _handleGroupSendAck）。
/// code=1 批量翻 sending→serverReceived；其他 code 标记失败。
Uint8List groupSendAck({int code = 1}) =>
    ImProtoResponse(type: MsgType.GROUP_SEND, code: code).writeToBuffer();

/// 群聊消息推送（type=GROUP_MSG_PUSH → _handleGroupPushMsg）。
Uint8List groupPush({
  required String msgId,
  required String from,
  required String groupId,
  String content = 'hi',
  int format = 1,
  String groupName = 'g',
}) {
  final push = GroupMsgPush(
    msgId: ProtoConverterUtil.snowflakeStringToInt64(msgId),
    from: ProtoConverterUtil.snowflakeStringToInt64(from),
    groupId: ProtoConverterUtil.snowflakeStringToInt64(groupId),
    groupName: groupName,
    content: content,
    format: format,
    time: Int64(DateTime.now().millisecondsSinceEpoch),
  );
  return ImProtoResponse(
          type: MsgType.GROUP_MSG_PUSH, payload: push.writeToBuffer())
      .writeToBuffer();
}

/// 群聊消息推送（带 @，type=GROUP_MSG_PUSH → _handleGroupPushMsg，
/// fix-group-profile-at 批次D：field 16 atUserIds 触发接收端被@提醒）。
Uint8List groupPushWithMention({
  required String msgId,
  required String from,
  required String groupId,
  String content = 'hi',
  int format = 1,
  String groupName = 'g',
  List<String> atUserIds = const [],
  bool atAll = false,
}) {
  final push = GroupMsgPush(
    msgId: ProtoConverterUtil.snowflakeStringToInt64(msgId),
    from: ProtoConverterUtil.snowflakeStringToInt64(from),
    groupId: ProtoConverterUtil.snowflakeStringToInt64(groupId),
    groupName: groupName,
    content: content,
    format: format,
    time: Int64(DateTime.now().millisecondsSinceEpoch),
    atUserIds: atUserIds.map(ProtoConverterUtil.snowflakeStringToInt64).toList(),
    atAll: atAll,
  );
  return ImProtoResponse(
          type: MsgType.GROUP_MSG_PUSH, payload: push.writeToBuffer())
      .writeToBuffer();
}

/// 已读回执推送（type=READ_RECEIPT_PUSH → _handleReadReceiptPush）。
/// chatType：1=C2C，2=群。
Uint8List readReceiptPush({
  required String from,
  required String to,
  required String lastReadMsgId,
  int chatType = 1,
}) {
  final p = ReadReceiptPush(
    fromUserId: ProtoConverterUtil.snowflakeStringToInt64(from),
    toUserId: ProtoConverterUtil.snowflakeStringToInt64(to),
    lastReadMsgId: ProtoConverterUtil.snowflakeStringToInt64(lastReadMsgId),
    chatType: chatType,
  );
  return ImProtoResponse(
          type: MsgType.READ_RECEIPT_PUSH, payload: p.writeToBuffer())
      .writeToBuffer();
}

/// 好友在线状态推送（type=PRESENCE_PUSH → _handleFriendPresencePush）。
Uint8List friendPresencePush({
  required String from,
  required bool online,
}) {
  final p = PresencePush(
    fromUserId: ProtoConverterUtil.snowflakeStringToInt64(from),
    online: online,
    time: Int64(DateTime.now().millisecondsSinceEpoch),
  );
  return ImProtoResponse(
          type: MsgType.PRESENCE_PUSH, payload: p.writeToBuffer())
      .writeToBuffer();
}

/// 群撤回的服务端响应（type=GROUP_WITHDRAW，靠 code 区分语义）。
/// code!=0：失败响应（payload 空）→ _handleGroupWithdrawMessage 分支1，回调撤回失败；
/// code==0：成功 ack（payload 空 → GroupWithdrawPush.msgId=0）→ 分支2，仅记日志。
Uint8List groupWithdrawResponse({required int code}) =>
    ImProtoResponse(type: MsgType.GROUP_WITHDRAW, code: code).writeToBuffer();

/// 群撤回的全员广播推送（type=GROUP_WITHDRAW, code=0, payload=GroupWithdrawPush）。
/// msgId!=0 → _handleGroupWithdrawMessage 分支3：DB 撤回 + 状态/撤回监听上送 UI。
Uint8List groupWithdrawPush({
  required String msgId,
  required String from,
  required String groupId,
  int code = 0,
}) {
  final push = GroupWithdrawPush(
    msgId: ProtoConverterUtil.snowflakeStringToInt64(msgId),
    from: ProtoConverterUtil.snowflakeStringToInt64(from),
    groupId: ProtoConverterUtil.snowflakeStringToInt64(groupId),
    withdrawTime: Int64(DateTime.now().millisecondsSinceEpoch),
  );
  return ImProtoResponse(
          type: MsgType.GROUP_WITHDRAW, code: code, payload: push.writeToBuffer())
      .writeToBuffer();
}
