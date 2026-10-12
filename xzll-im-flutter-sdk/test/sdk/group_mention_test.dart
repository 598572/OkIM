import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_sdk/protos/generated/im_message.pb.dart';
import 'package:xzll_im_sdk/src/utils/proto_converter_util.dart';

import '../fakes/proto_frames.dart';
import '../fakes/sdk_test_harness.dart';

/// fix-group-profile-at 批次D：@ 提醒 SDK 发/收契约。
/// M1 上行 sendGroupTextMessageWithMention 携带 atUserIds(proto field 11)；
/// M2 下行 GroupMsgPush 携带 atUserIds(field 16) → message.mentionedUserIds 含自己。
void main() {
  late TestSandbox s;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
  });

  test('M1: sendGroupTextMessageWithMention 上行携带 atUserIds(field 11)', () async {
    s.broker.addGroup('9001', ['1001', '1002']);
    await s.connectAs('1001');
    await s.client.sendGroupTextMessageWithMention(
      groupId: '9001',
      content: 'hi @B',
      mentionedUserIds: ['1002'],
    );
    await s.pump();

    final resp = ImProtoResponse.fromBuffer(s.channelOf('1001').sentFrames.last);
    expect(resp.type, MsgType.GROUP_SEND);
    final req = GroupSendReq.fromBuffer(resp.payload);
    expect(req.atUserIds.length, 1);
    expect(req.atUserIds.first.toInt(), 1002);
    expect(req.atAll, isFalse);
  });

  test('M2: 收到带 atUserIds 的群推 → message.mentionedUserIds 含自己', () async {
    await s.connectAs('1002');
    final mentions = <List<String>?>[];
    s.client.setMessageListener((m) => mentions.add(m.mentionedUserIds));

    s.broker.emit(
      '1002',
      groupPushWithMention(
        msgId: '7100',
        from: '1001',
        groupId: '9001',
        atUserIds: ['1002'],
      ),
    );
    await s.pump();

    expect(mentions, isNotEmpty);
    expect(mentions.last, contains('1002'));
  });

  test('M3: sendGroupTextMessageWithMention 携带引用回复 reply_info', () async {
    s.broker.addGroup('9001', ['1001', '1002']);
    await s.connectAs('1001');
    await s.client.sendGroupTextMessageWithMention(
      groupId: '9001',
      content: 'hi @B',
      mentionedUserIds: ['1002'],
      replyInfo: ReplyInfo(
        replyToMsgId: ProtoConverterUtil.snowflakeStringToInt64('100'),
        replyToContent: '原消息摘要',
        replyToUserId: ProtoConverterUtil.snowflakeStringToInt64('1002'),
        replyToNickname: '张三',
      ),
    );
    await s.pump();

    final resp = ImProtoResponse.fromBuffer(s.channelOf('1001').sentFrames.last);
    final req = GroupSendReq.fromBuffer(resp.payload);
    expect(req.hasReplyInfo(), isTrue);
    expect(req.replyInfo.replyToMsgId.toInt(), 100);
    expect(req.replyInfo.replyToContent, '原消息摘要');
    expect(req.replyInfo.replyToUserId.toInt(), 1002);
    expect(req.replyInfo.replyToNickname, '张三');
  });
}
