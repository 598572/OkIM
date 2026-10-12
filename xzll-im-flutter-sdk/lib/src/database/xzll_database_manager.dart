import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import '../media/media_cache_manager.dart';
import '../models/xzll_im_message.dart';
import '../utils/chat_id_utils.dart';
import '../utils/logger.dart';

/// SDK数据库管理器
///
/// 负责所有消息和会话的本地存储
class XZLLDatabaseManager {
  static XZLLDatabaseManager? _instance;
  Database? _database;
  String? _currentUserId;

  factory XZLLDatabaseManager() {
    _instance ??= XZLLDatabaseManager._internal();
    return _instance!;
  }

  XZLLDatabaseManager._internal();

  /// 初始化数据库
  Future<void> init({required String userId}) async {
    if (_currentUserId == userId && _database != null) {
      XZLLLogger.i('数据库已初始化，用户: $userId');
      return;
    }

    // 切换用户时关闭旧数据库连接，防止连接泄漏
    if (_database != null && _currentUserId != null && _currentUserId != userId) {
      XZLLLogger.i('🔄 切换用户 ($_currentUserId -> $userId)，关闭旧数据库连接');
      await close();
    }

    _currentUserId = userId;

    try {
      final databasesPath = await getDatabasesPath();
      final path = join(databasesPath, 'xzll_im_sdk_$userId.db');

      XZLLLogger.i('初始化SDK数据库: $path');

      _database = await openDatabase(
        path,
        version: 12,
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      );

      XZLLLogger.i('✅ SDK数据库初始化成功');
    } catch (e) {
      XZLLLogger.e('❌ SDK数据库初始化失败: $e');
      rethrow;
    }
  }

  /// 仅测试用：重置数据库单例状态（关闭连接 + 清空 userId/库引用），
  /// 供 XZLLIMClient.reset() 在每个测试 setUp 调用，保证跨用例隔离。
  /// ⚠️ 会删除 DB 文件，生产路径禁止调用。
  @visibleForTesting
  Future<void> resetForTest() async {
    String? path;
    try {
      path = _database?.path;
    } catch (_) {}
    try {
      await close();
    } catch (_) {}
    // 删除 DB 文件，避免跨用例数据残留（内存状态可清，但 DB 文件需显式删，
    // 否则下个用例 init 同一 xzll_im_sdk_{userId}.db 会读到旧消息）
    if (path != null) {
      try {
        await File(path).delete();
      } catch (_) {}
    }
    _database = null;
    _currentUserId = null;
  }

  /// 创建数据库表
  Future<void> _onCreate(Database db, int version) async {
    // 创建消息表
    await db.execute('''
      CREATE TABLE IF NOT EXISTS messages (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        clientMsgId TEXT,
        msgId TEXT,
        fromUserId TEXT NOT NULL,
        toUserId TEXT NOT NULL,
        chatId TEXT NOT NULL,
        content TEXT NOT NULL,
        type INTEGER NOT NULL,
        status INTEGER DEFAULT 0,
        timestamp INTEGER NOT NULL,
        groupId TEXT,
        isFavorite INTEGER DEFAULT 0,
        readCount INTEGER,
        from_nickname TEXT,
        from_avatar TEXT,
        replyToMsgId TEXT,
        replyToContent TEXT,
        replyToUserId TEXT,
        replyToNickname TEXT,
        created_at INTEGER DEFAULT (strftime('%s', 'now'))
      )
    ''');

    // 创建会话表
    await db.execute('''
      CREATE TABLE IF NOT EXISTS conversations (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        userId TEXT NOT NULL,
        targetUserId TEXT NOT NULL,
        chatId TEXT NOT NULL,
        chatType INTEGER DEFAULT 1,
        groupId TEXT,
        groupName TEXT,
        targetUserName TEXT,
        targetUserAvatar TEXT,
        lastMessage TEXT,
        lastMsgId TEXT,
        lastMsgTime INTEGER,
        lastMsgFormat INTEGER DEFAULT 1,
        unreadCount INTEGER DEFAULT 0,
        atMe INTEGER DEFAULT 0,
        created_at INTEGER DEFAULT (strftime('%s', 'now')),
        updated_at INTEGER DEFAULT (strftime('%s', 'now')),
        UNIQUE(userId, chatId)
      )
    ''');

    // 创建索引
    await db.execute('CREATE INDEX IF NOT EXISTS idx_messages_chatId ON messages(chatId)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_messages_timestamp ON messages(timestamp)');
    await db.execute("CREATE UNIQUE INDEX IF NOT EXISTS idx_messages_clientMsgId_unique ON messages(clientMsgId) WHERE clientMsgId IS NOT NULL AND clientMsgId != ''");
    await db.execute("CREATE UNIQUE INDEX IF NOT EXISTS idx_messages_msgId_unique ON messages(msgId) WHERE msgId IS NOT NULL AND msgId != ''");
    await db.execute('CREATE INDEX IF NOT EXISTS idx_messages_isFavorite ON messages(isFavorite)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_conversations_userId ON conversations(userId)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_conversations_lastMsgTime ON conversations(lastMsgTime)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_messages_groupId ON messages(groupId)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_conversations_groupId ON conversations(groupId)');

    // 创建草稿表（v3新增）
    await db.execute('''
      CREATE TABLE IF NOT EXISTS conversation_drafts (
        chat_id TEXT PRIMARY KEY,
        draft_content TEXT NOT NULL DEFAULT '',
        update_time INTEGER NOT NULL
      )
    ''');

    // 创建会话设置表（v3新增：免打扰/置顶）
    await db.execute('''
      CREATE TABLE IF NOT EXISTS conversation_settings (
        chat_id TEXT,
        user_id TEXT,
        muted INTEGER NOT NULL DEFAULT 0,
        pinned INTEGER NOT NULL DEFAULT 0,
        pinned_time INTEGER,
        PRIMARY KEY (chat_id, user_id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS group_members (
        group_id TEXT NOT NULL,
        user_id TEXT NOT NULL,
        nickname TEXT,
        head_image TEXT,
        member_role INTEGER DEFAULT 3,
        update_time INTEGER NOT NULL,
        PRIMARY KEY (group_id, user_id)
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_group_members_group ON group_members(group_id)');

    XZLLLogger.i('✅ SDK数据库表创建成功');
  }

  /// 数据库升级
  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 8) {
      // v8：群成员本地缓存（进群先展示缓存头像/昵称，后台刷新，避免每次进群闪烁）
      await db.execute('''
        CREATE TABLE IF NOT EXISTS group_members (
          group_id TEXT NOT NULL,
          user_id TEXT NOT NULL,
          nickname TEXT,
          head_image TEXT,
          member_role INTEGER DEFAULT 3,
          update_time INTEGER NOT NULL,
          PRIMARY KEY (group_id, user_id)
        )
      ''');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_group_members_group ON group_members(group_id)');
      XZLLLogger.i('✅ group_members 表已创建（群成员本地缓存）');
    }
    if (oldVersion < 9) {
      // v9：消息表存发送者昵称/头像（进群本地渲染首帧直接用，避免 id→账号闪烁）
      for (final col in ['from_nickname', 'from_avatar']) {
        try {
          await db.execute('ALTER TABLE messages ADD COLUMN $col TEXT');
        } catch (e) {
          XZLLLogger.w('messages.$col 字段可能已存在: $e');
        }
      }
      XZLLLogger.i('✅ messages.from_nickname/from_avatar 字段已添加');
    }
    if (oldVersion < 10) {
      // v10：会话表 atMe 标记（CH7W-069 有人@我 提示；已读/进入会话清零）
      try {
        await db.execute('ALTER TABLE conversations ADD COLUMN atMe INTEGER DEFAULT 0');
        XZLLLogger.i('✅ conversations.atMe 字段已添加');
      } catch (e) {
        XZLLLogger.w('conversations.atMe 字段可能已存在: $e');
      }
    }
    if (oldVersion < 11) {
      // v11：消息表引用回复持久化（E-UX 2026-10-07：群内助手回复的依据条可点击
      // 跳原消息；此前 replyTo 只在内存，重启/读缓存后引用条消失）
      for (final col in ['replyToMsgId', 'replyToContent', 'replyToUserId', 'replyToNickname']) {
        try {
          await db.execute('ALTER TABLE messages ADD COLUMN $col TEXT');
        } catch (e) {
          XZLLLogger.w('messages.$col 字段可能已存在: $e');
        }
      }
      XZLLLogger.i('✅ messages.replyTo* 字段已添加');
    }
    if (oldVersion < 12) {
      // v12：会话表昵称/头像落盘（走查反馈：冷启动列表先显示裸 userId/占位
      // 头像、服务端回来整列表跳一遍。把 enrich 拿到的展示信息持久化，
      // 冷启动首帧即完整形态，服务端只做静默校准——微信式体验）
      for (final col in ['targetUserName', 'targetUserAvatar']) {
        try {
          await db.execute('ALTER TABLE conversations ADD COLUMN $col TEXT');
        } catch (e) {
          XZLLLogger.w('conversations.$col 字段可能已存在: $e');
        }
      }
      XZLLLogger.i('✅ conversations.targetUserName/targetUserAvatar 字段已添加');
    }
    XZLLLogger.i('🔄 数据库升级: $oldVersion -> $newVersion');

    if (oldVersion < 7) {
      // 版本6→7：messages 表新增 readCount（群已读人数快照，避免重进会话闪 0/4）
      try {
        await db.execute('ALTER TABLE messages ADD COLUMN readCount INTEGER');
        XZLLLogger.i('✅ messages.readCount 字段已添加');
      } catch (e) {
        XZLLLogger.w('messages.readCount 字段可能已存在: $e');
      }
    }

    if (oldVersion < 2) {
      // 版本1→2：新增群聊支持字段
      final batch = db.batch();

      // conversations表新增字段
      try {
        batch.execute('ALTER TABLE conversations ADD COLUMN chatType INTEGER DEFAULT 1');
      } catch (e) {
        XZLLLogger.w('conversations.chatType 字段可能已存在: $e');
      }
      try {
        batch.execute('ALTER TABLE conversations ADD COLUMN groupId TEXT');
      } catch (e) {
        XZLLLogger.w('conversations.groupId 字段可能已存在: $e');
      }
      try {
        batch.execute('ALTER TABLE conversations ADD COLUMN groupName TEXT');
      } catch (e) {
        XZLLLogger.w('conversations.groupName 字段可能已存在: $e');
      }

      // messages表新增字段
      try {
        batch.execute('ALTER TABLE messages ADD COLUMN groupId TEXT');
      } catch (e) {
        XZLLLogger.w('messages.groupId 字段可能已存在: $e');
      }

      await batch.commit(continueOnError: true);

      // 重建conversations表以修改UNIQUE约束: (userId,targetUserId) -> (userId,chatId)
      // SQLite不支持直接修改约束，需要重建表
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS conversations_new (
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
            created_at INTEGER DEFAULT (strftime('%s', 'now')),
            updated_at INTEGER DEFAULT (strftime('%s', 'now')),
            UNIQUE(userId, chatId)
          )
        ''');
        await db.execute('''
          INSERT OR IGNORE INTO conversations_new 
            (id, userId, targetUserId, chatId, chatType, groupId, groupName, 
             lastMessage, lastMsgId, lastMsgTime, lastMsgFormat, unreadCount, 
             created_at, updated_at)
          SELECT 
            id, userId, targetUserId, chatId, chatType, groupId, groupName, 
             lastMessage, lastMsgId, lastMsgTime, lastMsgFormat, unreadCount, 
             created_at, updated_at
          FROM conversations
        ''');
        await db.execute('DROP TABLE conversations');
        await db.execute('ALTER TABLE conversations_new RENAME TO conversations');

        // 重建索引
        await db.execute('CREATE INDEX IF NOT EXISTS idx_conversations_userId ON conversations(userId)');
        await db.execute('CREATE INDEX IF NOT EXISTS idx_conversations_lastMsgTime ON conversations(lastMsgTime)');
        await db.execute('CREATE INDEX IF NOT EXISTS idx_conversations_groupId ON conversations(groupId)');

        XZLLLogger.i('✅ conversations表UNIQUE约束已更新为(userId, chatId)');
      } catch (e) {
        XZLLLogger.e('❌ 重建conversations表失败: $e');
      }

      // 新增索引
      try {
        await db.execute('CREATE INDEX IF NOT EXISTS idx_messages_groupId ON messages(groupId)');
        await _ensureMessageIdentityIndexes(db);
      } catch (e) {
        XZLLLogger.w('idx_messages_groupId 索引可能已存在: $e');
      }

      XZLLLogger.i('✅ 数据库升级到版本2完成');
    }

    // 版本2→3：新增草稿表 + 会话设置表（免打扰/置顶）
    if (oldVersion < 3) {
      await _upgradeV2ToV3(db);
    }

    // 版本3→4：消息收藏功能
    if (oldVersion < 4) {
      await _upgradeV3ToV4(db);
    }

    if (oldVersion < 5) {
      await _upgradeV4ToV5(db);
    }

    if (oldVersion < 6) {
      await _upgradeV5ToV6(db);
    }
  }

  /// 数据库升级：v2 → v3
  Future<void> _upgradeV2ToV3(Database db) async {
    XZLLLogger.i('🔄 数据库升级: v2 -> v3 (草稿 + 会话设置)');

    // 创建草稿表
    await db.execute('''
      CREATE TABLE IF NOT EXISTS conversation_drafts (
        chat_id TEXT PRIMARY KEY,
        draft_content TEXT NOT NULL DEFAULT '',
        update_time INTEGER NOT NULL
      )
    ''');

    // 创建会话设置表
    await db.execute('''
      CREATE TABLE IF NOT EXISTS conversation_settings (
        chat_id TEXT,
        user_id TEXT,
        muted INTEGER NOT NULL DEFAULT 0,
        pinned INTEGER NOT NULL DEFAULT 0,
        pinned_time INTEGER,
        PRIMARY KEY (chat_id, user_id)
      )
    ''');

    XZLLLogger.i('✅ 数据库升级到版本3完成');
  }

  /// 数据库升级：v3 → v4
  Future<void> _upgradeV3ToV4(Database db) async {
    XZLLLogger.i('🔄 数据库升级: v3 -> v4 (消息收藏)');

    // messages表新增isFavorite字段
    try {
      await db.execute('ALTER TABLE messages ADD COLUMN isFavorite INTEGER DEFAULT 0');
    } catch (e) {
      XZLLLogger.w('messages.isFavorite 字段可能已存在: $e');
    }

    // 新增收藏索引
    try {
      await db.execute('CREATE INDEX IF NOT EXISTS idx_messages_isFavorite ON messages(isFavorite)');
    } catch (e) {
      XZLLLogger.w('idx_messages_isFavorite 索引可能已存在: $e');
    }

    XZLLLogger.i('✅ 数据库升级到版本4完成');
  }

  /// 数据库升级：v4 -> v5
  ///
  /// 旧表把 clientMsgId / msgId 直接做 UNIQUE，空字符串也会参与唯一约束，
  /// 导致多条“尚未拿到服务端 msgId”的本地消息被 INSERT IGNORE 静默丢弃。
  /// v5 重建 messages 表，改为只约束非空 ID，并把时间戳升级为毫秒。
  Future<void> _upgradeV4ToV5(Database db) async {
    XZLLLogger.i('🔄 数据库升级: v4 -> v5 (消息双ID去重与毫秒时间戳)');

    try {
      await _rebuildMessagesTableForV5(db);
      await _ensureMessageIdentityIndexes(db);
      XZLLLogger.i('✅ 数据库升级到版本5完成');
    } catch (e) {
      XZLLLogger.e('❌ 数据库升级到版本5失败: $e');
      rethrow;
    }
  }

  Future<void> _ensureMessageIdentityIndexes(Database db) async {
    await db.execute('CREATE INDEX IF NOT EXISTS idx_messages_chatId ON messages(chatId)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_messages_timestamp ON messages(timestamp)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_messages_isFavorite ON messages(isFavorite)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_messages_groupId ON messages(groupId)');
    await db.execute(
      "CREATE UNIQUE INDEX IF NOT EXISTS idx_messages_clientMsgId_unique "
      "ON messages(clientMsgId) WHERE clientMsgId IS NOT NULL AND clientMsgId != ''",
    );
    await db.execute(
      "CREATE UNIQUE INDEX IF NOT EXISTS idx_messages_msgId_unique "
      "ON messages(msgId) WHERE msgId IS NOT NULL AND msgId != ''",
    );
  }

  Future<void> _rebuildMessagesTableForV5(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS messages_v5 (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        clientMsgId TEXT,
        msgId TEXT,
        fromUserId TEXT NOT NULL,
        toUserId TEXT NOT NULL,
        chatId TEXT NOT NULL,
        content TEXT NOT NULL,
        type INTEGER NOT NULL,
        status INTEGER DEFAULT 0,
        timestamp INTEGER NOT NULL,
        groupId TEXT,
        isFavorite INTEGER DEFAULT 0,
        created_at INTEGER DEFAULT (strftime('%s', 'now'))
      )
    ''');

    final existingRows = await db.query('messages', orderBy: 'id ASC');
    final seenClientIds = <String>{};
    final seenMsgIds = <String>{};

    for (final row in existingRows) {
      final normalized = Map<String, Object?>.from(row);
      final clientMsgId = _normalizeIdentity(row['clientMsgId']);
      final msgId = _normalizeIdentity(row['msgId']);

      if (clientMsgId != null && seenClientIds.contains(clientMsgId)) {
        continue;
      }
      if (msgId != null && seenMsgIds.contains(msgId)) {
        continue;
      }

      normalized['clientMsgId'] = clientMsgId;
      normalized['msgId'] = msgId;
      normalized['timestamp'] = _normalizeTimestampToMillis(row['timestamp']);
      normalized['isFavorite'] = row['isFavorite'] ?? 0;

      await db.insert('messages_v5', normalized, conflictAlgorithm: ConflictAlgorithm.ignore);

      if (clientMsgId != null) seenClientIds.add(clientMsgId);
      if (msgId != null) seenMsgIds.add(msgId);
    }

    await db.execute('DROP TABLE messages');
    await db.execute('ALTER TABLE messages_v5 RENAME TO messages');
  }

  /// 数据库升级：v5 → v6（媒体缓存初始化，无 schema 变更）
  Future<void> _upgradeV5ToV6(Database db) async {
    XZLLLogger.i('🔄 数据库升级: v5 -> v6 (媒体缓存初始化)');
    try {
      final manager = MediaCacheManager();
      await manager.initialize();
      XZLLLogger.i('✅ 数据库升级到版本6完成');
    } catch (e) {
      XZLLLogger.e('❌ 数据库升级到版本6失败: $e');
    }
  }

  // ==================== 消息操作 ====================

  /// 将数据库行 Map 转换为 XZLLIMMessage 对象
  ///
  /// 统一转换逻辑，避免多处重复
  static XZLLIMMessage _mapFromDbRow(Map<String, dynamic> map) {
    return XZLLIMMessage(
      clientMsgId: map['clientMsgId'] as String? ?? '',
      msgId: map['msgId'] as String? ?? '',
      fromUserId: map['fromUserId'] as String,
      toUserId: map['toUserId'] as String,
      content: map['content'] as String,
      type: map['type'] as int,
      timestamp: DateTime.fromMillisecondsSinceEpoch(_normalizeTimestampToMillis(map['timestamp'])),
      status: XZLLMessageStatus.fromCode(map['status'] as int? ?? 0),
      chatId: map['chatId'] as String,
      groupId: map['groupId'] as String?,
      isFavorite: (map['isFavorite'] as int? ?? 0) == 1,
      readCount: map['readCount'] as int?,
      fromNickname: map['from_nickname'] as String?,
      fromAvatar: map['from_avatar'] as String?,
      replyToMsgId: map['replyToMsgId'] as String?,
      replyToContent: map['replyToContent'] as String?,
      replyToUserId: map['replyToUserId'] as String?,
      replyToNickname: map['replyToNickname'] as String?,
    );
  }

  static String? _normalizeIdentity(Object? value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }

  static int _normalizeTimestampToMillis(Object? value) {
    final raw = value is int ? value : int.tryParse(value?.toString() ?? '') ?? 0;
    if (raw <= 0) return 0;
    return raw < 1000000000000 ? raw * 1000 : raw;
  }

  Map<String, Object?> _messageToDbMap(XZLLIMMessage message) {
    return {
      'clientMsgId': _normalizeIdentity(message.clientMsgId),
      'msgId': _normalizeIdentity(message.msgId),
      'fromUserId': message.fromUserId,
      'toUserId': message.toUserId,
      'chatId': message.chatId,
      'content': message.content,
      'type': message.type,
      'status': message.status.code,
      'timestamp': message.timestamp.millisecondsSinceEpoch,
      'groupId': _normalizeIdentity(message.groupId),
      'isFavorite': message.isFavorite ? 1 : 0,
      'readCount': message.readCount,
      'from_nickname': message.fromNickname,
      'from_avatar': message.fromAvatar,
      'replyToMsgId': _normalizeIdentity(message.replyToMsgId),
      'replyToContent': message.replyToContent,
      'replyToUserId': _normalizeIdentity(message.replyToUserId),
      'replyToNickname': message.replyToNickname,
    };
  }

  Map<String, Object?> _mergeMessageRow(Map<String, dynamic> existing, XZLLIMMessage incoming) {
    final incomingMap = _messageToDbMap(incoming);
    final existingStatus = (existing['status'] as int?) ?? 0;
    final incomingStatus = (incomingMap['status'] as int?) ?? 0;
    // status 只升不降（0=sending, 1=serverReceived, 3=unRead, 4=readed, 5=withdraw）
    final mergedStatus = incomingStatus > existingStatus ? incomingStatus : existingStatus;

    return {
      'clientMsgId': incomingMap['clientMsgId'] ?? existing['clientMsgId'],
      'msgId': incomingMap['msgId'] ?? existing['msgId'],
      'fromUserId': incomingMap['fromUserId'],
      'toUserId': incomingMap['toUserId'],
      'chatId': incomingMap['chatId'],
      'content': _mergeContentJson(
        existing['content'] as String? ?? '',
        incoming.content,
      ),
      'type': incomingMap['type'],
      'status': mergedStatus,
      'timestamp': incomingMap['timestamp'],
      'groupId': incomingMap['groupId'] ?? existing['groupId'],
      'isFavorite': ((existing['isFavorite'] as int? ?? 0) == 1 || incoming.isFavorite) ? 1 : 0,
      'readCount': incomingMap['readCount'] ?? existing['readCount'],
      'from_nickname': incomingMap['from_nickname'] ?? existing['from_nickname'],
      'from_avatar': incomingMap['from_avatar'] ?? existing['from_avatar'],
      // 引用回复：已有行可能是推送先到的无引用版本，历史/增量带回引用时补上
      'replyToMsgId': incomingMap['replyToMsgId'] ?? existing['replyToMsgId'],
      'replyToContent': incomingMap['replyToContent'] ?? existing['replyToContent'],
      'replyToUserId': incomingMap['replyToUserId'] ?? existing['replyToUserId'],
      'replyToNickname': incomingMap['replyToNickname'] ?? existing['replyToNickname'],
    };
  }

  /// 合并 content JSON：用服务端内容更新，但保留本地的媒体路径字段
  static const _localPathKeys = [
    'localThumbnailPath',
    'localVoicePath',
    'localVideoPath',
  ];

  String _mergeContentJson(String existingContent, String incomingContent) {
    if (existingContent.isEmpty) return incomingContent;
    if (incomingContent.isEmpty) return existingContent;

    final existingMap = _safeParseJson(existingContent);
    final incomingMap = _safeParseJson(incomingContent);
    if (existingMap == null) return incomingContent;
    if (incomingMap == null) return existingContent;

    // 用服务端内容为基础，补上本地的媒体路径
    for (final key in _localPathKeys) {
      final localPath = existingMap[key] as String?;
      if (localPath != null && localPath.isNotEmpty) {
        incomingMap[key] = localPath;
      }
    }

    return jsonEncode(incomingMap);
  }

  Map<String, dynamic>? _safeParseJson(String str) {
    try {
      return jsonDecode(str) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _findExistingMessageRow(
    XZLLIMMessage message, {
    String? clientMsgId,
    String? msgId,
    DatabaseExecutor? executor,
  }) async {
    final db = executor ?? _database!;
    final effectiveClientMsgId = _normalizeIdentity(clientMsgId ?? message.clientMsgId);
    final effectiveMsgId = _normalizeIdentity(msgId ?? message.msgId);

    XZLLLogger.d('[DB] 🔍 _findExistingMessageRow: effectiveClientMsgId=$effectiveClientMsgId, effectiveMsgId=$effectiveMsgId');

    if (effectiveMsgId != null) {
      final rows = await db.query(
        'messages',
        where: 'msgId = ?',
        whereArgs: [effectiveMsgId],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        XZLLLogger.d('[DB] 🔍 通过 msgId 匹配到已有记录: id=${rows.first['id']}');
        return rows.first;
      }
    }

    if (effectiveClientMsgId != null) {
      final rows = await db.query(
        'messages',
        where: 'clientMsgId = ?',
        whereArgs: [effectiveClientMsgId],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        XZLLLogger.d('[DB] 🔍 通过 clientMsgId 匹配到已有记录: id=${rows.first['id']}');
        return rows.first;
      }
    }

    // 兜底：自己发的群消息，本地记录 clientMsgId 有值但 msgId 为空，
    // 服务端推回来 msgId 有值但 clientMsgId 为空。两步关联：
    //  (1) content 精确匹配(无时间窗，推送延迟>2s 也能命中)——依赖服务端原样回推
    //      content(文本/图片/视频/文件 JSON 实测一致)；
    //  (2) content 落空时(如富媒体 JSON 在服务端被重新序列化致字段顺序/签名漂移)
    //      回退 timestamp±2s 联合兜底，避免 JSON 漂移导致 msgId 永空 → 该消息永远撤不了。
    // 两步都"多命中拒绝盲填"：连发同内容/同类型消息 + 推送乱序时，宁可回填失败
    // (撤回入口的 msgId 空拦截会兜住，最坏是撤不了)也不交叉错位填错行(填错=撤错消息)。
    if (effectiveMsgId != null && effectiveClientMsgId == null) {
      // (1) content 精确匹配(content 为空的系统/撤回消息不会被回推关联，跳过)
      if (message.content.isNotEmpty) {
        final contentRows = await db.query(
          'messages',
          where: 'chatId = ? AND fromUserId = ? AND type = ? AND content = ? AND (msgId IS NULL OR msgId = \'\')',
          whereArgs: [message.chatId, message.fromUserId, message.type, message.content],
          orderBy: 'id ASC',
          limit: 2,
        );
        if (contentRows.length == 1) {
          XZLLLogger.d('[DB] 🔍 通过内容精确匹配(chatId+fromUserId+type+content)匹配到已有记录: id=${contentRows.first['id']}');
          return contentRows.first;
        }
        if (contentRows.length > 1) {
          XZLLLogger.w('[DB] ⚠️ content精确匹配命中 ${contentRows.length} 条空msgId行，可能乱序，拒绝盲填避免错位');
          return null;
        }
      }
      // (2) timestamp±2s 兜底(content 落空时)
      final ts = message.timestamp.millisecondsSinceEpoch;
      final tsRows = await db.query(
        'messages',
        where: 'chatId = ? AND fromUserId = ? AND type = ? AND timestamp BETWEEN ? AND ? AND (msgId IS NULL OR msgId = \'\')',
        whereArgs: [message.chatId, message.fromUserId, message.type, ts - 2000, ts + 2000],
        orderBy: 'id ASC',
        limit: 2,
      );
      if (tsRows.length == 1) {
        XZLLLogger.d('[DB] 🔍 回退 timestamp±2s 匹配命中(可能 content JSON 漂移): id=${tsRows.first['id']}');
        return tsRows.first;
      }
      if (tsRows.length > 1) {
        XZLLLogger.w('[DB] ⚠️ timestamp匹配命中 ${tsRows.length} 条空msgId行，拒绝盲填避免错位');
        return null;
      }
    }

    XZLLLogger.d('[DB] 🔍 _findExistingMessageRow: 未找到匹配记录');
    return null;
  }

  /// 插入或更新消息
  /// 返回 true=新插入，false=合并更新已有记录
  /// 保存或更新消息。
  ///
  /// 返回 `true` 表示新插入，`false` 表示与已有记录合并更新。
  /// 当数据库未初始化或写入异常时**抛出异常**，调用方可据此判定持久化是否真正成功。
  Future<bool> insertOrUpdateMessage(XZLLIMMessage message) async {
    if (_database == null) {
      throw StateError('[DB] 数据库未初始化，无法保存消息: clientMsgId=${message.clientMsgId}');
    }

    XZLLLogger.i('[DB] 📥 insertOrUpdateMessage 开始: clientMsgId=${message.clientMsgId}, msgId=${message.msgId}, chatId=${message.chatId}, type=${message.type}, status=${message.status.code}, fromUserId=${message.fromUserId}, toUserId=${message.toUserId}, timestamp=${message.timestamp.millisecondsSinceEpoch}');

    bool inserted = false;
    await _database!.transaction((txn) async {
      final existing = await _findExistingMessageRow(message, executor: txn);
      if (existing == null) {
        XZLLLogger.i('[DB] ✅ 未找到已有记录，执行 INSERT');
        final dbMap = _messageToDbMap(message);
        XZLLLogger.i('[DB] 📝 INSERT 数据: $dbMap');
        await txn.insert('messages', dbMap);
        inserted = true;
      } else {
        XZLLLogger.i('[DB] 🔄 找到已有记录 id=${existing['id']}, 已有clientMsgId=${existing['clientMsgId']}, 已有msgId=${existing['msgId']}, 已有status=${existing['status']}');
        final merged = _mergeMessageRow(existing, message);
        XZLLLogger.i('[DB] 📝 MERGE 后数据: clientMsgId=${merged['clientMsgId']}, msgId=${merged['msgId']}, status=${merged['status']}');
        await txn.update(
          'messages',
          merged,
          where: 'id = ?',
          whereArgs: [existing['id']],
        );
      }
    });

    XZLLLogger.i('[DB] 📤 insertOrUpdateMessage 完成: clientMsgId=${message.clientMsgId}, msgId=${message.msgId}, isNew=$inserted');
    return inserted;
  }

  /// 批量插入消息（去重）
  ///
  /// 使用batch事务批量操作，先收集所有已存在的ID集合，
  /// 再批量插入不存在的消息，显著提升离线同步性能。
  Future<int> insertMessagesIfNotExist(List<XZLLIMMessage> messages) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return 0;
    }

    if (messages.isEmpty) return 0;

    try {
      int count = 0;

      await _database!.transaction((txn) async {
        for (final msg in messages) {
          final existing = await _findExistingMessageRow(msg, executor: txn);
          if (existing == null) {
            await txn.insert('messages', _messageToDbMap(msg));
            count++;
          } else {
            await txn.update(
              'messages',
              _mergeMessageRow(existing, msg),
              where: 'id = ?',
              whereArgs: [existing['id']],
            );
          }
        }
      });

      XZLLLogger.i('💾 批量合并完成: total=${messages.length}, inserted=$count, merged=${messages.length - count}');
      return count;
    } catch (e) {
      XZLLLogger.e('❌ 批量插入消息失败: $e');
      return 0;
    }
  }

  /// 获取所有 sending 状态的消息
  Future<List<XZLLIMMessage>> getSendingMessages() async {
    if (_database == null) return [];
    try {
      final rows = await _database!.query(
        'messages',
        where: 'status = ?',
        whereArgs: [XZLLMessageStatus.sending.code],
        orderBy: 'timestamp ASC',
      );
      return rows.map((map) => _mapFromDbRow(map)).toList();
    } catch (e) {
      XZLLLogger.e('❌ 获取sending消息失败: $e');
      return [];
    }
  }

  /// 获取两个用户之间的聊天消息
  Future<List<XZLLIMMessage>> getMessagesBetweenUsers(
    String userId1,
    String userId2, {
    int limit = 50,
    int offset = 0,
  }) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return [];
    }

    try {
      // 构建chatId（两种顺序都要匹配）
      final chatId1 = ChatIdUtils.generateC2CChatId(userId1, userId2);
      final chatId2 = ChatIdUtils.generateC2CChatId(userId2, userId1);

      final List<Map<String, dynamic>> result = await _database!.query(
        'messages',
        where: 'chatId = ? OR chatId = ?',
        whereArgs: [chatId1, chatId2],
        orderBy: 'timestamp ASC, id ASC',
        limit: limit,
        offset: offset,
      );

      return result.map((map) => _mapFromDbRow(map)).toList();
    } catch (e) {
      XZLLLogger.e('❌ 查询消息失败: $e');
      return [];
    }
  }

  /// 更新消息状态
  ///
  /// 优先按clientMsgId查找，找不到则fallback到msgId查找（群聊ACK场景）。
  /// 单调守卫：已读(4)/已撤回(5) 是终态，只允许更高状态覆盖，不允许迟到/重试 ACK
  /// 把已读降回未读（fix-c2c-read-flaky，对齐 _mergeMessageRow 的 status 只升不降）；
  /// 未达终态时自由流转（0→1→3→4、失败 -1 可随时置、撤回 5 可覆盖已读）。
  Future<void> updateMessageStatus(String clientMsgId, int status, {String? msgId, int? timestamp}) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return;
    }

    try {
      final Map<String, dynamic> updateData = {'status': status};
      if (msgId != null && msgId.isNotEmpty) {
        updateData['msgId'] = msgId;
      }
      if (timestamp != null) {
        updateData['timestamp'] = timestamp;
      }

      // 终态保护：status < 4（未读/送达/发送中/失败）时自由更新；
      // status >= 4（已读/已撤回）时仅允许更高状态覆盖（如撤回覆盖已读）。
      final readedCode = XZLLMessageStatus.readed.code;
      final String monotonicGuard = ' AND (status < $readedCode OR ? > status)';

      // 优先按clientMsgId查找（C2C场景）
      int count = 0;
      if (clientMsgId.isNotEmpty) {
        count = await _database!.update(
          'messages',
          updateData,
          where: 'clientMsgId = ?$monotonicGuard',
          whereArgs: [clientMsgId, status],
        );
      }

      // Fallback: 按msgId查找（群聊ACK场景：服务端只返回msgId，无clientMsgId）
      if (count == 0 && msgId != null && msgId.isNotEmpty) {
        count = await _database!.update(
          'messages',
          updateData,
          where: 'msgId = ?$monotonicGuard',
          whereArgs: [msgId, status],
        );
        if (count > 0) {
          XZLLLogger.d('✅ 消息状态已更新(通过服务端msgId匹配): $msgId -> $status');
        }
      }

      if (count == 0 && clientMsgId.isNotEmpty) {
        count = await _database!.update(
          'messages',
          updateData,
          where: 'msgId = ?$monotonicGuard',
          whereArgs: [clientMsgId, status],
        );
        if (count > 0) {
          XZLLLogger.d('✅ 消息状态已更新(通过msgId匹配): $clientMsgId -> $status');
        }
      } else if (count > 0) {
        XZLLLogger.d('✅ 消息状态已更新: $clientMsgId -> $status');
      }
    } catch (e) {
      XZLLLogger.e('❌ 更新消息状态失败: $e');
    }
  }

  /// 更新单条消息的群已读人数快照（feat-group-read-count-refresh：进群对齐后落库，
  /// 重进会话直接展示持久化值，避免每次进群都先 0 后 N 的闪烁）。
  Future<void> updateMessageReadCount(String chatId, String msgId, int readCount) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return;
    }
    if (chatId.isEmpty || msgId.isEmpty) return;
    try {
      await _database!.update(
        'messages',
        {'readCount': readCount},
        where: 'msgId = ? AND chatId = ?',
        whereArgs: [msgId, chatId],
      );
    } catch (e) {
      XZLLLogger.e('❌ 更新消息已读人数失败: $e');
    }
  }

  /// 覆盖式写入群成员本地缓存（进群 HTTP 拉取后落库，供下次进群首帧直接渲染）。
  /// [members] 元素字段：userId / nickname / headImage / memberRole。
  /// 真·覆盖语义（走查回归实锤）：先删本群不在最新名单里的行再 upsert——
  /// 原实现只增不删，已退群成员（如群助手停用后的机器人）永久残留缓存，
  /// 成员数在新旧名单间来回跳（「已读 0/4」↔「已读 0/5」）。
  Future<void> upsertGroupMembers(String groupId, List<Map<String, dynamic>> members) async {
    if (_database == null || groupId.isEmpty || members.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    await _database!.transaction((txn) async {
      final freshIds = <String>{};
      for (final m in members) {
        final userId = m['userId']?.toString() ?? '';
        if (userId.isEmpty) continue;
        freshIds.add(userId);
        await txn.insert(
          'group_members',
          {
            'group_id': groupId,
            'user_id': userId,
            'nickname': m['nickname']?.toString(),
            'head_image': m['headImage']?.toString(),
            'member_role': m['memberRole'] as int? ?? 3,
            'update_time': now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      // 剪掉缓存里已不在最新名单中的成员（退群/被移出/机器人停用解除）
      final stale = await txn.query(
        'group_members',
        columns: ['user_id'],
        where: 'group_id = ?',
        whereArgs: [groupId],
      );
      for (final row in stale) {
        final userId = row['user_id']?.toString() ?? '';
        if (userId.isNotEmpty && !freshIds.contains(userId)) {
          await txn.delete(
            'group_members',
            where: 'group_id = ? AND user_id = ?',
            whereArgs: [groupId, userId],
          );
        }
      }
    });
  }

  /// 读群成员本地缓存。
  Future<List<Map<String, dynamic>>> getGroupMembersByGroupId(String groupId) async {
    if (_database == null || groupId.isEmpty) return [];
    try {
      final rows = await _database!.query(
        'group_members',
        where: 'group_id = ?',
        whereArgs: [groupId],
      );
      return rows.map((row) => {
        'userId': row['user_id'],
        'nickname': row['nickname'],
        'headImage': row['head_image'],
        'memberRole': row['member_role'],
      }).toList();
    } catch (e) {
      XZLLLogger.e('❌ 读群成员缓存失败: $e');
      return [];
    }
  }

  /// 根据 msgId + chatId 获取消息（用于下载完成后更新 content）
  Future<XZLLIMMessage?> getMessageByMsgId(String msgId, String chatId) async {
    if (_database == null) return null;
    try {
      final rows = await _database!.query(
        'messages',
        where: 'msgId = ? AND chatId = ?',
        whereArgs: [msgId, chatId],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return _mapFromDbRow(rows.first);
    } catch (e) {
      XZLLLogger.e('查询消息失败: $e');
      return null;
    }
  }

  /// 根据 clientMsgId 获取消息（用于重试/重发）
  Future<XZLLIMMessage?> getMessageByClientMsgId(String clientMsgId) async {
    if (_database == null) return null;
    try {
      final rows = await _database!.query(
        'messages',
        where: 'clientMsgId = ?',
        whereArgs: [clientMsgId],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return _mapFromDbRow(rows.first);
    } catch (e) {
      XZLLLogger.e('查询消息失败: $e');
      return null;
    }
  }

  /// 将所有 status=sending 的消息标记为 sendFailed
  /// 在 SDK 初始化时调用，清理上次会话残留的 sending 状态
  Future<void> markStaleSendingAsFailed({List<String> excludeClientMsgIds = const []}) async {
    if (_database == null) return;
    try {
      int count;
      if (excludeClientMsgIds.isNotEmpty) {
        final placeholders = List.filled(excludeClientMsgIds.length, '?').join(',');
        count = await _database!.update(
          'messages',
          {'status': -1},
          where: 'status = ? AND clientMsgId NOT IN ($placeholders)',
          whereArgs: [0, ...excludeClientMsgIds],
        );
      } else {
        count = await _database!.update(
          'messages',
          {'status': -1},
          where: 'status = ?',
          whereArgs: [0],
        );
      }
      if (count > 0) {
        XZLLLogger.i('🧹 已将 $count 条残留 sending 消息标记为 sendFailed');
      }
    } catch (e) {
      XZLLLogger.e('❌ 清理 sending 消息失败: $e');
    }
  }

  /// 更新消息 content 字段（用于写入本地媒体路径）
  Future<void> updateMessageContent(String msgId, String chatId, String newContent) async {
    if (_database == null) return;
    try {
      await _database!.update(
        'messages',
        {'content': newContent},
        where: 'msgId = ? AND chatId = ?',
        whereArgs: [msgId, chatId],
      );
    } catch (e) {
      XZLLLogger.e('更新消息content失败: $e');
    }
  }

  // ==================== 会话操作 ====================

  /// 插入或更新会话
  ///
  /// 使用 onConflict: update 策略：存在则更新lastMessage等字段，不存在则插入。
  /// 对于 unreadCount：如果是自己发送的消息(自身会话更新)，保持原值；如果是收到的新消息，累加。
  Future<void> insertOrUpdateConversation({
    required String userId,
    required String targetUserId,
    required String chatId,
    String? lastMessage,
    String? lastMsgId,
    int? lastMsgTime,
    int lastMsgFormat = 1,
    int unreadCount = 0,
    bool incrementUnread = false,
    int chatType = 1,
    String? groupId,
    String? groupName,

    /// CH7W-069 有人@我：null=不动原值；true=置位（收到@我/@所有人）；
    /// false=清除。普通新消息不传，保留既有标记（微信语义：@提示保留到已读）
    bool? atMeFlag,
  }) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return;
    }

    try {
      await _database!.transaction((txn) async {
        // 查询是否已存在该会话（在事务内）
        final existing = await txn.query(
          'conversations',
          where: 'chatId = ? AND userId = ?',
          whereArgs: [chatId, userId],
          limit: 1,
        );

        if (existing.isNotEmpty) {
          // 已存在 -> 更新
          final updateData = <String, dynamic>{
            'lastMessage': lastMessage ?? existing.first['lastMessage'],
            'lastMsgId': lastMsgId ?? existing.first['lastMsgId'],
            'lastMsgTime': lastMsgTime ?? existing.first['lastMsgTime'],
            'lastMsgFormat': lastMsgFormat,
            'updated_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
          };

          if (incrementUnread) {
            // 收到新消息，未读数累加
            final currentUnread = (existing.first['unreadCount'] as int?) ?? 0;
            updateData['unreadCount'] = currentUnread + 1;
          } else {
            // 自己发送的消息，未读数保持不变
            updateData['unreadCount'] = existing.first['unreadCount'] ?? 0;
          }

          if (atMeFlag != null) {
            updateData['atMe'] = atMeFlag ? 1 : 0;
          }

          // PP-146 加固：UPDATE 分支此前不写 targetUserId，只有 INSERT 会写，
          // 空值一旦写入便永久修不回来；会话列表靠该字段批量补昵称头像。
          // 仅在非空时覆盖，避免把已有值冲成空串。
          if (targetUserId.isNotEmpty) {
            updateData['targetUserId'] = targetUserId;
          }

          await txn.update(
            'conversations',
            updateData,
            where: 'chatId = ? AND userId = ?',
            whereArgs: [chatId, userId],
          );
          XZLLLogger.d('💾 会话已更新: $chatId');
        } else {
          // 不存在 -> 插入新记录
          await txn.insert(
            'conversations',
            {
              'userId': userId,
              'targetUserId': targetUserId,
              'chatId': chatId,
              'chatType': chatType,
              'groupId': groupId ?? '',
              'groupName': groupName ?? '',
              'lastMessage': lastMessage ?? '',
              'lastMsgId': lastMsgId ?? '',
              'lastMsgTime': lastMsgTime ?? DateTime.now().millisecondsSinceEpoch ~/ 1000,
              'lastMsgFormat': lastMsgFormat,
              'unreadCount': incrementUnread ? 1 : unreadCount,
              'atMe': atMeFlag == true ? 1 : 0,
            'created_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
            'updated_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
          },
        );
        XZLLLogger.d('💾 新会话已创建: $chatId');
      }
      });
    } catch (e) {
      XZLLLogger.e('❌ 保存会话失败: $e');
    }
  }

  /// 获取用户的所有会话
  Future<List<Map<String, dynamic>>> getAllConversations(String userId) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return [];
    }

    try {
      final List<Map<String, dynamic>> result = await _database!.query(
        'conversations',
        where: 'userId = ?',
        whereArgs: [userId],
        orderBy: 'lastMsgTime DESC',
      );

      XZLLLogger.i('📋 查询到 ${result.length} 个会话');
      return result;
    } catch (e) {
      XZLLLogger.e('❌ 查询会话失败: $e');
      return [];
    }
  }

  /// 更新会话未读数
  Future<void> updateConversationUnreadCount(String userId, String chatId, int unreadCount) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return;
    }

    try {
      await _database!.update(
        'conversations',
        {
          'unreadCount': unreadCount,
          // CH7W-069 修正：atMe 不在此清除——本方法被「会话内自动已读」高频
          // 调用，会把刚置位的 [有人@我] 毫秒级抹掉；清零走独立 clearAtMeFlag
          // （仅进入会话加载完成/长按标已读两个真读点调用）
          'updated_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        },
        where: 'userId = ? AND chatId = ?',
        whereArgs: [userId, chatId],
      );

      XZLLLogger.d('✅ 会话未读数已更新: chatId=$chatId -> $unreadCount');
    } catch (e) {
      XZLLLogger.e('❌ 更新会话未读数失败: $e');
    }
  }

  /// 会话展示信息（昵称/头像）批量落盘（走查反馈：冷启动列表先显示裸
  /// userId/占位头像，服务端回来整列表跳一遍——把 enrich 拿到的展示信息
  /// 持久化，下次冷启动首帧即完整形态，服务端只做静默校准）。
  /// [items] 元素字段：chatId / targetUserName / targetUserAvatar；
  /// 空值不覆盖（保留已有），群聊可只传 groupName 场景下的空昵称。
  Future<void> updateConversationDisplayInfo(
    String userId,
    List<Map<String, String>> items,
  ) async {
    if (_database == null || items.isEmpty) return;
    try {
      final batch = _database!.batch();
      for (final item in items) {
        final chatId = item['chatId'] ?? '';
        if (chatId.isEmpty) continue;
        final name = item['targetUserName'] ?? '';
        final avatar = item['targetUserAvatar'] ?? '';
        if (name.isEmpty && avatar.isEmpty) continue;
        final data = <String, dynamic>{
          'updated_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        };
        if (name.isNotEmpty) data['targetUserName'] = name;
        if (avatar.isNotEmpty) data['targetUserAvatar'] = avatar;
        batch.update(
          'conversations',
          data,
          where: 'userId = ? AND chatId = ?',
          whereArgs: [userId, chatId],
        );
      }
      await batch.commit(noResult: true);
      XZLLLogger.d('💾 会话展示信息已落盘 ${items.length} 条');
    } catch (e) {
      XZLLLogger.e('❌ 落盘会话展示信息失败: $e');
    }
  }

  /// CH7W-069：清除 [有人@我] 标记（独立于未读清零——后者被会话内自动已读
  /// 高频调用，挂靠会把刚置位的标记秒清）。仅在「真正读掉」时调用：
  /// 进入会话历史加载完成 / 长按标为已读。
  Future<void> clearAtMeFlag(String userId, String chatId) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return;
    }

    try {
      await _database!.update(
        'conversations',
        {'atMe': 0},
        where: 'userId = ? AND chatId = ?',
        whereArgs: [userId, chatId],
      );
      XZLLLogger.d('✅ [有人@我] 标记已清除: $chatId');
    } catch (e) {
      XZLLLogger.e('❌ 清除 [有人@我] 标记失败: $e');
    }
  }

  /// 获取群聊会话列表
  ///
  /// [userId] 当前用户ID
  ///
  /// 返回所有群聊类型的会话
  Future<List<Map<String, dynamic>>> getGroupConversations(String userId) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return [];
    }

    try {
      final List<Map<String, dynamic>> result = await _database!.query(
        'conversations',
        where: 'userId = ? AND chatType = ?',
        whereArgs: [userId, ChatIdUtils.chatTypeGroup],
        orderBy: 'lastMsgTime DESC',
      );

      XZLLLogger.i('📋 查询到 ${result.length} 个群聊会话');
      return result;
    } catch (e) {
      XZLLLogger.e('❌ 查询群聊会话失败: $e');
      return [];
    }
  }

  /// 根据chatId获取消息列表
  ///
  /// [chatId] 会话ID
  /// [limit] 每次加载的消息数量，默认50条
  /// [offset] 偏移量，用于分页加载
  Future<List<XZLLIMMessage>> getMessagesByChatId(
    String chatId, {
    int limit = 50,
    int offset = 0,
  }) async {
    if (_database == null) {
      XZLLLogger.e('[DB] ❌ 数据库未初始化，无法查询消息');
      return [];
    }

    try {
      final List<Map<String, dynamic>> result = await _database!.query(
        'messages',
        where: 'chatId = ?',
        whereArgs: [chatId],
        orderBy: 'timestamp ASC, id ASC',
        limit: limit,
        offset: offset,
      );

      XZLLLogger.i('[DB] 📋 getMessagesByChatId 查询: chatId=$chatId, limit=$limit, offset=$offset, 结果条数=${result.length}');
      for (int i = 0; i < result.length; i++) {
        final row = result[i];
        XZLLLogger.d('[DB]   [$i] id=${row['id']}, clientMsgId=${row['clientMsgId']}, msgId=${row['msgId']}, status=${row['status']}, type=${row['type']}, fromUserId=${row['fromUserId']}, timestamp=${row['timestamp']}');
      }

      return result.map((map) => _mapFromDbRow(map)).toList();
    } catch (e) {
      XZLLLogger.e('[DB] ❌ 根据chatId查询消息失败: $e');
      return [];
    }
  }

  /// 根据会话ID获取最新的消息（按时间倒序）
  ///
  /// 与 [getMessagesByChatId] 的区别是排序方向不同：
  /// 此方法返回时间戳最大的 N 条消息，用于断网时补齐本地最新消息。
  Future<List<XZLLIMMessage>> getLatestMessagesByChatId(
    String chatId, {
    int limit = 50,
  }) async {
    if (_database == null) {
      XZLLLogger.e('[DB] ❌ 数据库未初始化，无法查询消息');
      return [];
    }

    try {
      final List<Map<String, dynamic>> result = await _database!.query(
        'messages',
        where: 'chatId = ?',
        whereArgs: [chatId],
        orderBy: 'timestamp DESC, id DESC',
        limit: limit,
      );

      XZLLLogger.i('[DB] 📋 getLatestMessagesByChatId 查询: chatId=$chatId, limit=$limit, 结果条数=${result.length}');
      return result.map((map) => _mapFromDbRow(map)).toList();
    } catch (e) {
      XZLLLogger.e('[DB] ❌ 根据chatId查询最新消息失败: $e');
      return [];
    }
  }

  /// 查询群通话 CALL 消息（feat-call-group 8.2：通话历史/未接红点群通话数据源）
  ///
  /// type=12（CALL_MSG）且 groupId 非空（群消息入库都带 groupId 列，c2c 为 null）。
  /// 被邀成员的群通话不在 /history REST 返回内（calleeId=null 只回主叫），从消息侧补齐。
  Future<List<XZLLIMMessage>> getGroupCallMessages({int limit = 100}) async {
    if (_database == null) {
      XZLLLogger.e('[DB] ❌ 数据库未初始化，无法查询群通话消息');
      return [];
    }

    try {
      final results = await _database!.query(
        'messages',
        where: "type = ? AND groupId IS NOT NULL AND groupId != ''",
        whereArgs: [12],
        orderBy: 'timestamp DESC, id DESC',
        limit: limit,
      );
      XZLLLogger.i('[DB] 📋 getGroupCallMessages 查询: 结果条数=${results.length}');
      return results.map((map) => _mapFromDbRow(map)).toList();
    } catch (e) {
      XZLLLogger.e('[DB] ❌ 查询群通话消息失败: $e');
      return [];
    }
  }

  /// 清空当前用户数据
  Future<void> clearUserData() async {
    if (_database == null) {
      return;
    }

    try {
      await _database!.delete('messages');
      await _database!.delete('conversations');
      XZLLLogger.i('🗑️ 已清空用户数据');
    } catch (e) {
      XZLLLogger.e('❌ 清空数据失败: $e');
    }
  }

  /// 清空指定会话的本地消息（走查 7 轮：清空聊天记录，仅清自己视角）。
  /// 同时重置该会话的 lastMessage/unreadCount（不删 conversation 行，避免会话消失）。
  Future<int> clearMessagesByChatId(String chatId, {String? userId}) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return 0;
    }

    try {
      final count = await _database!.delete(
        'messages',
        where: 'chatId = ?',
        whereArgs: [chatId],
      );
      // 重置会话摘要（存在才更新）
      final values = <String, Object?>{
        'lastMessage': '',
        'unreadCount': 0,
        'atMe': 0, // CH7W-069：清空记录=读掉一切，[有人@我] 一并清除
        'updated_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      };
      if (userId != null && userId.isNotEmpty) {
        await _database!.update(
          'conversations',
          values,
          where: 'userId = ? AND chatId = ?',
          whereArgs: [userId, chatId],
        );
      } else {
        await _database!.update(
          'conversations',
          values,
          where: 'chatId = ?',
          whereArgs: [chatId],
        );
      }
      XZLLLogger.i('🗑️ 已清空会话本地消息: chatId=$chatId, 删除 $count 条');
      return count;
    } catch (e) {
      XZLLLogger.e('❌ 清空会话消息失败: $e');
      return 0;
    }
  }

  // ==================== 已读状态 & 搜索 ====================

  /// 更新指定会话中所有早于lastReadMsgId的消息为已读状态
  ///
  /// [chatId] 会话ID
  /// [lastReadMsgId] 最后已读消息的服务端ID
  Future<void> updateMessageReadStatus(String chatId, String lastReadMsgId) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return;
    }
    if (chatId.isEmpty || lastReadMsgId.isEmpty) return;

    try {
      // 获取lastReadMsgId对应的时间戳
      final targetMsgs = await _database!.query(
        'messages',
        where: 'chatId = ? AND msgId = ?',
        whereArgs: [chatId, lastReadMsgId],
        limit: 1,
      );

      if (targetMsgs.isEmpty) {
        XZLLLogger.w('未找到目标消息: chatId=$chatId, msgId=$lastReadMsgId');
        return;
      }

      final targetTimestamp = targetMsgs.first['timestamp'] as int? ?? 0;

      // 更新该会话中所有早于等于该时间戳且status < 4的消息为已读
      final count = await _database!.update(
        'messages',
        {'status': 4}, // 4 = readed
        where: 'chatId = ? AND timestamp <= ? AND status IN (?, ?)',
        whereArgs: [chatId, targetTimestamp, 1, 3],
      );

      XZLLLogger.i('✅ 已更新 $count 条消息为已读: chatId=$chatId, lastReadMsgId=$lastReadMsgId');
    } catch (e) {
      XZLLLogger.e('❌ 更新消息已读状态失败: $e');
    }
  }

  /// 本地消息搜索（按关键词模糊匹配content字段）
  ///
  /// [keyword] 搜索关键词
  /// [limit] 返回条数限制，默认50
  /// 返回匹配的消息列表
  Future<List<XZLLIMMessage>> searchMessagesLocal(String keyword, {int limit = 50}) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return [];
    }
    if (keyword.trim().isEmpty) return [];

    try {
      // 转义 LIKE 通配符，防止关键词中的 % 和 _ 被误解释
      final escaped = keyword
          .replaceAll('\\', '\\\\')
          .replaceAll('%', '\\%')
          .replaceAll('_', '\\_');
      final results = await _database!.query(
        'messages',
        where: 'content LIKE ? ESCAPE "\\"',
        whereArgs: ['%$escaped%'],
        orderBy: 'timestamp DESC',
        limit: limit,
      );

      final messages = results.map((map) => _mapFromDbRow(map)).toList();
      XZLLLogger.i('🔍 本地搜索完成: keyword="$keyword", 匹配${messages.length}条');
      return messages;
    } catch (e) {
      XZLLLogger.e('❌ 本地消息搜索失败: $e');
      return [];
    }
  }

  // ==================== 收藏操作 ====================

  /// 更新消息收藏状态
  Future<void> updateMessageFavorite(String msgId, bool favorite) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return;
    }
    try {
      await _database!.update(
        'messages',
        {'isFavorite': favorite ? 1 : 0},
        where: 'msgId = ?',
        whereArgs: [msgId],
      );
    } catch (e) {
      XZLLLogger.e('❌ 更新消息收藏状态失败: $e');
    }
  }

  /// 获取收藏的消息列表
  Future<List<XZLLIMMessage>> getFavoriteMessages({int limit = 50, int offset = 0}) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return [];
    }
    try {
      final results = await _database!.query(
        'messages',
        where: 'isFavorite = 1',
        orderBy: 'timestamp DESC',
        limit: limit,
        offset: offset,
      );
      return results.map((map) => _mapFromDbRow(map)).toList();
    } catch (e) {
      XZLLLogger.e('❌ 获取收藏消息失败: $e');
      return [];
    }
  }

  // ==================== 消息撤回操作 ====================

  /// 撤回对方的消息（标记为已撤回，内容改为"对方撤回了一条消息"）
  Future<void> withdrawMessage(String chatId, String msgId) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return;
    }
    try {
      final count = await _database!.update(
        'messages',
        {
          'status': XZLLMessageStatus.withdraw.code,
          'content': '对方撤回了一条消息',
        },
        where: 'chatId = ? AND msgId = ?',
        whereArgs: [chatId, msgId],
      );
      XZLLLogger.i('🗑️ 撤回消息: chatId=$chatId, msgId=$msgId, updated=$count');
    } catch (e) {
      XZLLLogger.e('❌ 撤回消息失败: $e');
    }
  }

  /// 撤回自己的消息（标记为已撤回，内容改为"你撤回了一条消息"）
  Future<void> withdrawMyMessage(String chatId, String msgId) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return;
    }
    try {
      final count = await _database!.update(
        'messages',
        {
          'status': XZLLMessageStatus.withdraw.code,
          'content': '你撤回了一条消息',
        },
        where: 'chatId = ? AND msgId = ?',
        whereArgs: [chatId, msgId],
      );
      XZLLLogger.i('🗑️ 撤回自己的消息: chatId=$chatId, msgId=$msgId, updated=$count');
    } catch (e) {
      XZLLLogger.e('❌ 撤回自己的消息失败: $e');
    }
  }

  // ==================== 草稿操作 ====================

  /// 保存草稿
  Future<void> saveDraft(String chatId, String content) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return;
    }
    try {
      await _database!.execute(
        'INSERT OR REPLACE INTO conversation_drafts (chat_id, draft_content, update_time) VALUES (?, ?, ?)',
        [chatId, content, DateTime.now().millisecondsSinceEpoch ~/ 1000],
      );
      XZLLLogger.d('📝 草稿已保存: chatId=$chatId');
    } catch (e) {
      XZLLLogger.e('❌ 保存草稿失败: $e');
    }
  }

  /// 获取草稿
  Future<String> getDraft(String chatId) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return '';
    }
    try {
      final result = await _database!.query(
        'conversation_drafts',
        columns: ['draft_content'],
        where: 'chat_id = ?',
        whereArgs: [chatId],
      );
      if (result.isNotEmpty) {
        return result.first['draft_content'] as String? ?? '';
      }
      return '';
    } catch (e) {
      XZLLLogger.e('❌ 获取草稿失败: $e');
      return '';
    }
  }

  /// 删除草稿
  Future<void> deleteDraft(String chatId) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return;
    }
    try {
      await _database!.delete(
        'conversation_drafts',
        where: 'chat_id = ?',
        whereArgs: [chatId],
      );
      XZLLLogger.d('🗑️ 草稿已删除: chatId=$chatId');
    } catch (e) {
      XZLLLogger.e('❌ 删除草稿失败: $e');
    }
  }

  /// 获取所有草稿
  Future<Map<String, String>> getAllDrafts() async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return {};
    }
    try {
      final result = await _database!.query('conversation_drafts');
      final drafts = <String, String>{};
      for (final row in result) {
        final chatId = row['chat_id'] as String;
        final content = row['draft_content'] as String? ?? '';
        drafts[chatId] = content;
      }
      return drafts;
    } catch (e) {
      XZLLLogger.e('❌ 获取所有草稿失败: $e');
      return {};
    }
  }

  // ==================== 会话设置操作（免打扰/置顶）====================

  /// 设置会话免打扰状态
  Future<void> setConversationMuted(String chatId, String userId, bool muted) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return;
    }
    try {
      await _database!.execute(
        'INSERT OR REPLACE INTO conversation_settings (chat_id, user_id, muted, pinned, pinned_time) '
        'VALUES (?, ?, ?, '
        'COALESCE((SELECT pinned FROM conversation_settings WHERE chat_id = ? AND user_id = ?), 0), '
        'COALESCE((SELECT pinned_time FROM conversation_settings WHERE chat_id = ? AND user_id = ?), NULL))',
        [chatId, userId, muted ? 1 : 0, chatId, userId, chatId, userId],
      );
      XZLLLogger.d('🔔 会话免打扰已设置: chatId=$chatId, muted=$muted');
    } catch (e) {
      XZLLLogger.e('❌ 设置免打扰失败: $e');
    }
  }

  /// 设置会话置顶状态
  Future<void> setConversationPinned(String chatId, String userId, bool pinned) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return;
    }
    try {
      final pinnedTime = pinned ? DateTime.now().millisecondsSinceEpoch ~/ 1000 : null;
      await _database!.execute(
        'INSERT OR REPLACE INTO conversation_settings (chat_id, user_id, muted, pinned, pinned_time) '
        'VALUES (?, ?, '
        'COALESCE((SELECT muted FROM conversation_settings WHERE chat_id = ? AND user_id = ?), 0), '
        '?, ?)',
        [chatId, userId, chatId, userId, pinned ? 1 : 0, pinnedTime],
      );
      XZLLLogger.d('📌 会话置顶已设置: chatId=$chatId, pinned=$pinned');
    } catch (e) {
      XZLLLogger.e('❌ 设置置顶失败: $e');
    }
  }

  /// 查询会话是否免打扰
  Future<bool> isConversationMuted(String chatId, String userId) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return false;
    }
    try {
      final result = await _database!.query(
        'conversation_settings',
        columns: ['muted'],
        where: 'chat_id = ? AND user_id = ?',
        whereArgs: [chatId, userId],
      );
      if (result.isNotEmpty) {
        return (result.first['muted'] as int? ?? 0) == 1;
      }
      return false;
    } catch (e) {
      XZLLLogger.e('❌ 查询免打扰状态失败: $e');
      return false;
    }
  }

  /// 获取所有置顶的会话ID列表
  Future<List<String>> getPinnedChatIds(String userId) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return [];
    }
    try {
      final result = await _database!.query(
        'conversation_settings',
        columns: ['chat_id'],
        where: 'user_id = ? AND pinned = 1',
        whereArgs: [userId],
        orderBy: 'pinned_time DESC',
      );
      return result.map((row) => row['chat_id'] as String).toList();
    } catch (e) {
      XZLLLogger.e('❌ 获取置顶会话列表失败: $e');
      return [];
    }
  }

  /// 获取所有会话设置
  Future<Map<String, Map<String, dynamic>>> getAllConversationSettings(String userId) async {
    if (_database == null) {
      XZLLLogger.e('数据库未初始化');
      return {};
    }
    try {
      final result = await _database!.query(
        'conversation_settings',
        where: 'user_id = ?',
        whereArgs: [userId],
      );
      final settings = <String, Map<String, dynamic>>{};
      for (final row in result) {
        final chatId = row['chat_id'] as String;
        settings[chatId] = {
          'muted': (row['muted'] as int? ?? 0) == 1,
          'pinned': (row['pinned'] as int? ?? 0) == 1,
          'pinnedTime': row['pinned_time'] as int?,
        };
      }
      return settings;
    } catch (e) {
      XZLLLogger.e('❌ 获取所有会话设置失败: $e');
      return {};
    }
  }

  /// 关闭数据库
  Future<void> close() async {
    await _database?.close();
    _database = null;
    XZLLLogger.i('数据库已关闭');
  }
}
