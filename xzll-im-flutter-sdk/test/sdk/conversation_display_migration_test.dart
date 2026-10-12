import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xzll_im_sdk/src/database/xzll_database_manager.dart';

/// v11 → v12 迁移：conversations 加 targetUserName/targetUserAvatar 两列
/// （走查反馈：昵称/头像落盘，冷启动首帧完整形态）。旧数据保留、新列可写。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  // 全局 openDatabase 走 FFI 工厂（与 sdk_test_harness 同口径）
  databaseFactory = databaseFactoryFfi;

  test('v11 旧库升级到 v12：新列存在、旧数据保留、展示信息可写', () async {
    final db = await openDatabase(
      'xzll_im_sdk_migration_user.db',
      version: 11,
      onCreate: (db, v) async {
        // 手造 v11 形态 conversations 表（无 targetUserName/targetUserAvatar）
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
            atMe INTEGER DEFAULT 0,
            created_at INTEGER DEFAULT (strftime('%s','now')),
            updated_at INTEGER DEFAULT (strftime('%s','now')),
            UNIQUE(userId, chatId)
          )
        ''');
        await db.insert('conversations', {
          'userId': 'migration_user',
          'targetUserId': 'u2',
          'chatId': '100-1-migration_user-u2',
          'chatType': 1,
          'lastMessage': 'legacy',
          'unreadCount': 2,
        });
      },
    );
    await db.close();

    final manager = XZLLDatabaseManager();
    await manager.init(userId: 'migration_user');

    final rows = await manager.getAllConversations('migration_user');
    expect(rows, hasLength(1), reason: '旧数据保留');
    expect(rows.first['unreadCount'], 2, reason: '原字段不受迁移影响');
    expect(rows.first.containsKey('targetUserName'), isTrue,
        reason: 'v12 列已补齐');

    // 新列可写可读（覆盖语义：空值不覆盖）
    await manager.updateConversationDisplayInfo('migration_user', [
      {
        'chatId': '100-1-migration_user-u2',
        'targetUserName': '小明',
        'targetUserAvatar': 'http://a/x.png',
      },
    ]);
    final after = await manager.getAllConversations('migration_user');
    expect(after.first['targetUserName'], '小明');
    expect(after.first['targetUserAvatar'], 'http://a/x.png');

    await manager.close();
  });
}
