import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_sdk/protos/generated/im_message.pb.dart';

import '../fakes/sdk_test_harness.dart';

/// fix-call-initiate-link 2.3：sendCall* 入口 sessionId 前置校验（D3）。
///
/// Req2「会话标识转换失败不得静默归零」在 SDK 侧的实现 = sendCall* 入口
/// isValidSnowflakeId 前置校验，非法时抛 ArgumentError（不静默归零传 0）。
/// 不改全局 snowflakeStringToInt64（c2c/group 故意依赖归零防护）。
void main() {
  late TestSandbox s;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
  });

  const validSessionId = '123456789012345'; // 15 位数字，合法雪花
  const uuidSessionId = '550e8400e29b41c4a7e9a8f'; // UUID hex，非法

  test('合法 sessionId → 发出 CALL_OFFER 且 sessionId 非 0（不归零）', () async {
    await s.connectAs('1001');

    s.client.sendCallOffer(
      toUserId: '1002',
      callType: 1,
      roomName: 'room1',
      sessionId: validSessionId,
    );
    await s.pump();

    final frames = s.channelOf('1001').sentFrames;
    expect(frames, isNotEmpty);
    final req = ImProtoRequest.fromBuffer(frames.last);
    expect(req.type, MsgType.CALL_OFFER);
    final offer = CallOfferReq.fromBuffer(req.payload);
    expect(offer.sessionId, Int64.parseInt(validSessionId),
        reason: '合法 sessionId 应与输入数值一致（不归零、不截断）');
  });

  test('非法 sessionId(UUID hex) → sendCallOffer 抛异常且不写 socket', () async {
    await s.connectAs('1001');
    final before = s.channelOf('1001').sentCount;

    expect(
      () => s.client.sendCallOffer(
        toUserId: '1002',
        callType: 1,
        roomName: 'r',
        sessionId: uuidSessionId,
      ),
      throwsArgumentError,
    );
    await s.pump();
    expect(s.channelOf('1001').sentCount, before, reason: '非法 sessionId 不应写 socket');
  });

  test('非法 sessionId → sendCallAnswer 抛异常', () async {
    await s.connectAs('1001');
    expect(
      () => s.client.sendCallAnswer(
        sessionId: uuidSessionId,
        fromUserId: '1001',
        toUserId: '1002',
      ),
      throwsArgumentError,
    );
  });

  test('非法 sessionId → sendCallReject 抛异常', () async {
    await s.connectAs('1001');
    expect(
      () => s.client.sendCallReject(
        sessionId: uuidSessionId,
        fromUserId: '1001',
        toUserId: '1002',
      ),
      throwsArgumentError,
    );
  });

  test('非法 sessionId → sendCallEnd 抛异常', () async {
    await s.connectAs('1001');
    expect(
      () => s.client.sendCallEnd(
        sessionId: uuidSessionId,
        fromUserId: '1001',
        toUserId: '1002',
      ),
      throwsArgumentError,
    );
  });
}
