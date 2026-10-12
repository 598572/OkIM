import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xzll_im_sdk/src/config/xzll_im_config.dart';
import 'package:xzll_im_sdk/src/core/xzll_im_client.dart';

import '../fakes/sdk_test_harness.dart';

/// feat-call-group P1-4：getGroupCallMessages 本地查询（群通话历史/未接红点的被邀成员数据源）。
/// 钉三件事：只取 type=12 且 groupId 非空；单聊 CALL 消息（groupId 空）不混入；
/// 非通话群消息（type≠12）不混入；limit 生效。
void main() {
  late TestSandbox s;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
    s.client.init(XZLLIMConfig(
      baseUrl: 'http://test.local',
      wsBaseUrl: 'ws://test.local',
      appId: 'test',
    ));
    await s.connectAs('u1');
  });

  tearDown(() {
    XZLLIMClient.debugHttpClient = null;
  });

  Future<Database> openSdkDb() async {
    // 与 XZLLDatabaseManager 同路径规则：xzll_im_sdk_$userId.db（harness 已设 databasesPath）
    final path = '${s.databasesPath}/xzll_im_sdk_u1.db';
    return databaseFactory.openDatabase(path);
  }

  Future<void> insertMessage(Database db, {
    required String msgId,
    required int type,
    String? groupId,
    int timestamp = 1700000000000,
  }) async {
    await db.insert('messages', {
      'msgId': msgId,
      'clientMsgId': 'c_$msgId',
      'fromUserId': 'u2',
      'toUserId': 'u1',
      'chatId': groupId != null ? 'chat_$groupId' : 'chat_c2c',
      'content': '{"callId":"x","status":2,"duration":10}',
      'type': type,
      'status': 4,
      'timestamp': timestamp,
      'groupId': groupId,
    });
  }

  test('只返回群通话消息(type=12 且 groupId 非空)，单聊 CALL 与普通群消息不混入', () async {
    final db = await openSdkDb();
    await insertMessage(db, msgId: 'm1', type: 12, groupId: '9001'); // 群通话 ✅
    await insertMessage(db, msgId: 'm2', type: 12, groupId: null); // 单聊通话 ❌
    await insertMessage(db, msgId: 'm3', type: 1, groupId: '9001'); // 普通群文本 ❌
    // 注意：不 close——sqflite_ffi 同路径返回单例，close 会关掉 manager 正持有的连接

    final messages = await s.client.getGroupCallMessages();

    expect(messages.length, 1, reason: '只有 1 条群通话消息');
    expect(messages.first.msgId, 'm1');
    expect(messages.first.groupId, '9001');
    expect(messages.first.type, 12);
  });

  test('按时间倒序返回且 limit 生效', () async {
    final db = await openSdkDb();
    for (var i = 0; i < 3; i++) {
      await insertMessage(db,
          msgId: 'm$i', type: 12, groupId: '9001', timestamp: 1700000000000 + i * 1000);
    }
    // 注意：不 close——同上

    final messages = await s.client.getGroupCallMessages(limit: 2);

    expect(messages.length, 2, reason: 'limit=2 只回 2 条');
    expect(messages.first.msgId, 'm2', reason: '最新的在前（timestamp DESC）');
  });
}
