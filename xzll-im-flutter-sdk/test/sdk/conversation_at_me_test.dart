import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xzll_im_sdk/src/database/xzll_database_manager.dart';

import '../fakes/proto_frames.dart';
import '../fakes/sdk_test_harness.dart';

/// CH7W-069 有人@我：SDK 会话 atMe 标记全链路。
///
/// 数据面：GroupMsgPush.atUserIds(field 16)/atAll(field 17) → 收消息置位
/// conversations.atMe；updateConversationUnreadCount（标已读）清零；
/// 普通新消息不动原值（微信语义：@提示保留到已读）。
/// 另钉 v9→v10 迁移：旧库无 atMe 列，升级后列存在且旧数据默认 0。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  group('收群消息 → 会话 atMe 置位/保留/清零', () {
    late TestSandbox s;

    setUp(() async {
      s = bootstrap();
      await s.client.reset();
    });

    Future<int> atMeOfFirstConversation() async {
      final convs = await s.client.getConversations();
      expect(convs, isNotEmpty, reason: '收消息后应已落会话');
      return (convs.first['atMe'] as int?) ?? 0;
    }

    test('被@（field 16 含我）→ atMe=1', () async {
      s.broker.addGroup('9001', ['1001', '1002']);
      await s.connectAs('1002');

      s.broker.emit(
        '1002',
        groupPushWithMention(
          msgId: '7200',
          from: '1001',
          groupId: '9001',
          atUserIds: ['1002'],
        ),
      );
      await s.pump();

      expect(await atMeOfFirstConversation(), 1,
          reason: '被@后会话必须置 [有人@我] 标记');
    });

    test('@所有人（atAll）→ atMe=1，且消息携带特殊值 all 供客户端同口径判断', () async {
      s.broker.addGroup('9001', ['1001', '1002']);
      await s.connectAs('1002');

      final mentions = <List<String>?>[];
      s.client.setMessageListener((m) => mentions.add(m.mentionedUserIds));

      s.broker.emit(
        '1002',
        groupPushWithMention(
          msgId: '7201',
          from: '1001',
          groupId: '9001',
          atAll: true,
        ),
      );
      await s.pump();

      expect(await atMeOfFirstConversation(), 1, reason: '@所有人同样触发 [有人@我]');
      expect(mentions.last, contains('all'),
          reason: 'atAll 必须折入 mentionedUserIds（客户端 push 链同口径置位）');
    });

    test('普通消息不置位；@消息置位保留；仅 clearAtMeFlag（真读点）清除', () async {
      s.broker.addGroup('9001', ['1001', '1002']);
      await s.connectAs('1002');

      // 普通消息
      s.broker.emit(
        '1002',
        groupPushWithMention(msgId: '7202', from: '1001', groupId: '9001'),
      );
      await s.pump();
      expect(await atMeOfFirstConversation(), 0, reason: '普通消息不产生 @ 提示');

      // 被@
      s.broker.emit(
        '1002',
        groupPushWithMention(
          msgId: '7203',
          from: '1001',
          groupId: '9001',
          atUserIds: ['1002'],
        ),
      );
      await s.pump();
      expect(await atMeOfFirstConversation(), 1);

      // 再来普通消息：标记保留（微信语义）
      s.broker.emit(
        '1002',
        groupPushWithMention(msgId: '7204', from: '1001', groupId: '9001'),
      );
      await s.pump();
      expect(await atMeOfFirstConversation(), 1, reason: '普通新消息不得清除 @ 提示');

      // CH7W-069 修正：未读清零（会话内自动已读）不再连带清 atMe——
      // 真机实锤「置位后毫秒级被秒清」根因即此挂靠
      final chatId = (await s.client.getConversations()).first['chatId'] as String;
      await s.client.updateConversationUnreadCount(chatId, 0);
      expect(await atMeOfFirstConversation(), 1,
          reason: '自动已读不得清除 [有人@我]');

      // 真读点（进入会话加载完成/长按标已读）显式清除
      await s.client.clearAtMeFlag(chatId);
      expect(await atMeOfFirstConversation(), 0, reason: '真读点清除标记');
    });
  });

  group('v9 → v10 迁移', () {
    test('旧库升级后 conversations.atMe 列存在且旧数据默认 0', () async {
      final db = await openDatabase(
        'xzll_im_sdk_migration_user.db',
        version: 9,
        onCreate: (db, v) async {
          // 手造 v9 形态 conversations 表（无 atMe 列）
          await db.execute('''
            CREATE TABLE conversations (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              userId TEXT NOT NULL,
              targetUserId TEXT NOT NULL,
              chatId TEXT NOT NULL,
              chatType INTEGER DEFAULT 1,
              groupId TEXT,
              groupName TEXT,
              lastMessage TEXT,
              lastMsgId TEXT,
              lastMsgTime INTEGER,
              lastMsgFormat INTEGER DEFAULT 1,
              unreadCount INTEGER DEFAULT 0,
              created_at INTEGER DEFAULT (strftime('%s','now')),
              updated_at INTEGER DEFAULT (strftime('%s','now')),
              UNIQUE(userId, chatId)
            )
          ''');
          await db.insert('conversations', {
            'userId': 'migration_user',
            'targetUserId': '9001',
            'chatId': 'im-2-9001',
            'chatType': 2,
            'lastMessage': 'legacy',
            'unreadCount': 3,
          });
        },
      );
      await db.close();

      final manager = XZLLDatabaseManager();
      await manager.init(userId: 'migration_user');

      final rows = await manager.getAllConversations('migration_user');
      expect(rows, hasLength(1), reason: '旧数据保留');
      expect(rows.first['atMe'], 0, reason: '旧数据 atMe 默认 0');
      expect(rows.first['unreadCount'], 3, reason: '原字段不受迁移影响');
    });
  });
}
