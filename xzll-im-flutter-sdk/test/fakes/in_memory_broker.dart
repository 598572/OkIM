import 'package:xzll_im_sdk/protos/generated/im_message.pb.dart';
import 'package:xzll_im_sdk/src/utils/proto_converter_util.dart';

import 'fake_ws_channel.dart';
import 'proto_frames.dart';

/// 内存"假服务端"：把多个 FakeWsChannel 连起来，可编排发送/ACK/推送/断联/重复推送。
///
/// 典型用法：[register] 返回的 channel 交给 client.connect 的 channelFactory；
/// client 发出的字节经 [FakeWsChannel.onSent] 进入 [_onClientSent]，按策略回 ACK/推送。
class InMemoryBroker {
  final Map<String, FakeWsChannel> _channels = {};
  final Map<String, Set<String>> groupMembers = {};
  int _nextMsgId = 1000;

  /// client 发送后，自动回 serverReceived ACK 给发送方。
  bool autoAckOnSend = true;
  /// client 发送后，自动把消息推送到接收方 channel。
  bool autoDeliverToRecipient = true;
  /// 推送到接收方后，再给发送方补一个送达 ACK（status=3）。
  bool autoDeliveryAck = false;

  /// 注册一个客户端身份，返回绑定到 broker 的 fake channel。
  FakeWsChannel register(String userId) {
    final ch = FakeWsChannel(onSent: (bytes) => _onClientSent(userId, bytes));
    _channels[userId] = ch;
    return ch;
  }

  /// 登记群成员（用于群发分发）。
  void addGroup(String groupId, Iterable<String> memberIds) {
    groupMembers.putIfAbsent(groupId, () => <String>{}).addAll(memberIds);
  }

  /// 服务端 → 指定客户端：注入原始字节（手动构造特殊场景用）。
  void emit(String userId, List<int> bytes) =>
      _channels[userId]?.inject(bytes);

  String _newMsgId() => '${_nextMsgId++}';

  void _onClientSent(String senderId, List<int> bytes) {
    final req = ImProtoRequest.fromBuffer(bytes);
    switch (req.type) {
      case MsgType.C2C_SEND:
        _handleC2CSend(req);
        break;
      case MsgType.GROUP_SEND:
        _handleGroupSend(req);
        break;
      default:
        // ACK / 透传类：测试按需用 emit 手动注入，broker 不自动处理。
        break;
    }
  }

  void _handleC2CSend(ImProtoRequest req) {
    final s = C2CSendReq.fromBuffer(req.payload);
    final clientMsgId = ProtoConverterUtil.bytesToUuidString(s.clientMsgId);
    final from = ProtoConverterUtil.int64ToSnowflakeString(s.from);
    final to = ProtoConverterUtil.int64ToSnowflakeString(s.to);
    final msgId = _newMsgId();

    if (autoAckOnSend) {
      _channels[from]?.inject(
          c2cAck(clientMsgId: clientMsgId, status: 1, msgId: msgId));
    }
    if (autoDeliverToRecipient) {
      _channels[to]?.inject(c2cPush(
        msgId: msgId,
        from: from,
        to: to,
        content: s.content,
        format: s.format,
        clientMsgId: clientMsgId,
      ));
    }
    if (autoDeliveryAck) {
      _channels[from]?.inject(
          c2cAck(clientMsgId: clientMsgId, status: 3, msgId: msgId));
    }
  }

  void _handleGroupSend(ImProtoRequest req) {
    final g = GroupSendReq.fromBuffer(req.payload);
    final from = ProtoConverterUtil.int64ToSnowflakeString(g.from);
    final groupId = ProtoConverterUtil.int64ToSnowflakeString(g.groupId);
    final msgId = _newMsgId();

    if (autoAckOnSend) {
      _channels[from]?.inject(groupSendAck(code: 1));
    }
    if (autoDeliverToRecipient) {
      for (final m in groupMembers[groupId] ?? const <String>{}) {
        if (m == from) continue;
        _channels[m]?.inject(groupPush(
          msgId: msgId,
          from: from,
          groupId: groupId,
          content: g.content,
          format: g.format,
        ));
      }
    }
  }
}
