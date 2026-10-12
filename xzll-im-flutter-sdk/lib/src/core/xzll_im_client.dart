import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

import 'package:fixnum/fixnum.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:meta/meta.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:xzll_im_sdk/protos/generated/im_message.pb.dart';
import 'package:xzll_im_sdk/src/config/xzll_im_config.dart';
import 'package:xzll_im_sdk/src/core/xzll_im_callbacks.dart';
import 'package:xzll_im_sdk/src/database/xzll_database_manager.dart';
import 'package:xzll_im_sdk/src/media/media_download_manager.dart';
import 'package:xzll_im_sdk/src/models/xzll_im_message.dart';
import 'package:xzll_im_sdk/src/models/xzll_im_user.dart';
import 'package:xzll_im_sdk/src/utils/chat_id_utils.dart';
import 'package:xzll_im_sdk/src/utils/history_response.dart';
import 'package:xzll_im_sdk/src/utils/logger.dart';
import 'package:xzll_im_sdk/src/utils/proto_converter_util.dart';
import 'package:xzll_im_sdk/src/utils/uuid_generator.dart';

/// XZLL IM SDK 核心客户端类
///
/// 这是SDK的主入口，提供连接、消息、会话等所有核心功能
class XZLLIMClient {
  // 单例模式
  static final XZLLIMClient _instance = XZLLIMClient._internal();
  factory XZLLIMClient() => _instance;
  XZLLIMClient._internal();

  // 配置
  XZLLIMConfig? _config;

  // 用户信息
  String _currentUserId = '';
  String _token = '';
  String _refreshToken = '';

  // WebSocket连接
  WebSocketChannel? _channel;
  StreamSubscription? _streamSubscription;

  // 数据库管理器
  final XZLLDatabaseManager _databaseManager = XZLLDatabaseManager();

  // 媒体下载管理器
  final MediaDownloadManager _mediaDownloadManager = MediaDownloadManager();

  /// 媒体下载完成通知流，UI 层可监听以刷新对应消息气泡
  Stream<MapEntry<String, String>> get onMediaDownloadComplete =>
      _mediaDownloadManager.onDownloadComplete;

  // ✅ 消息去重缓存（短期缓存：挡住重复推送，最终一致性以本地DB为准）
  final Map<String, int> _messageCache = {};
  static const int _maxCacheSize = 1000;
  static const int _messageCacheTtlMs = 2 * 60 * 1000;

  // ✅ 当前打开的会话ID（用于上下文感知ACK）
  String _currentOpenChatId = '';

  // ✅ 自动重连配置
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;

  // SEC-31: WS 重连失败后的 token 自动刷新（与 HTTP 层 auth_interceptor 的
  // refresh 冷却语义对齐）。成功/失败都记冷却，防止 refreshToken 失效时
  // "刷新→重连失败→再刷新"死循环打爆服务端 /oauth/refresh 与 IP 锁计数。
  DateTime? _lastTokenRefreshAttempt;
  static const Duration _tokenRefreshCooldown = Duration(seconds: 30);
  bool _tokenRefreshInFlight = false;
  void Function()? _tokenInvalidListener;
  // Fix 7: 使用 config 中的 webSocketRetryCount，未配置时默认无限重连
  int get _maxReconnectAttempts => _config?.webSocketRetryCount ?? 999999;
  static const Duration _minReconnectDelay = Duration(seconds: 1);
  static const Duration _maxReconnectDelay = Duration(seconds: 30);
  bool _isManualDisconnect = false;
  bool _isAppInBackground = false;
  bool _isSyncingOfflineMessages = false;

  // Fix 1+5+6: 消息重试队列（离线排队 + 自动重试 + 重连冲刷）
  final Map<String, _PendingSendTask> _pendingSends = {};
  final Map<String, Timer> _messageRetryTimers = {};
  static const int _maxMessageRetry = 3;

  // 监听器
  XZLLMessageListener? _messageListener;
  XZLLMessageStatusListener? _messageStatusListener;
  XZLLMessageWithdrawnListener? _messageWithdrawnListener;
  XZLLGroupWithdrawResultListener? _groupWithdrawResultListener;
  // 群撤回"单飞"关联：服务端错误响应 payload 为空(不带 msgId)，
  // 靠发包时记下的挂起 msgId 把失败关联回 UI。UI 层保证同一时刻至多一条在途。
  String? _pendingGroupWithdrawMsgId;
  XZLLReadReceiptListener? _readReceiptListener;
  XZLLTypingStatusListener? _typingStatusListener;
  XZLLFriendRequestPushListener? _friendRequestPushListener;
  XZLLFriendResponsePushListener? _friendResponsePushListener;
  XZLLFriendPresenceListener? _friendPresenceListener;
  XZLLCallSignalingListener? _callSignalingListener;
  XZLLConnectionStatus _connectionStatus = XZLLConnectionStatus.disconnected;

  // 连接状态变化流
  final _connectionStatusController = StreamController<XZLLConnectionStatus>.broadcast();
  Stream<XZLLConnectionStatus> get connectionStatusStream => _connectionStatusController.stream;

  /// 离线消息同步完成通知流
  final _offlineSyncController = StreamController<bool>.broadcast();
  Stream<bool> get onOfflineSyncComplete => _offlineSyncController.stream;

  /// 获取当前连接状态
  XZLLConnectionStatus get connectionStatus => _connectionStatus;

  /// 是否已连接
  bool get isConnected => _connectionStatus == XZLLConnectionStatus.connected;

  /// 初始化SDK
  ///
  /// [config] SDK配置
  void init(XZLLIMConfig config) {
    _config = config;
    _mediaDownloadManager.initialize();
    XZLLLogger.i('XZLL IM SDK 初始化完成');
  }

  // ==================== 仅测试用（@visibleForTesting）====================

  /// 测试用：注入 http.Client 拦截置顶/免打扰请求；为 null 时使用全局 http。
  @visibleForTesting
  static http.Client? debugHttpClient;

  /// 重置客户端全部内存状态（单例隔离，每个测试 setUp 必调）。
  @visibleForTesting
  Future<void> reset() async {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    for (final t in _messageRetryTimers.values) {
      t.cancel();
    }
    _messageRetryTimers.clear();
    _pendingSends.clear();
    _messageCache.clear();
    _streamSubscription?.cancel();
    _streamSubscription = null;
    await _channel?.sink.close();
    _channel = null;
    _connectionStatus = XZLLConnectionStatus.disconnected;
    _currentUserId = '';
    _token = '';
    // SEC-31: 重置 token 刷新冷却（切账号/重登后新会话不应继承旧冷却）
    _refreshToken = '';
    _lastTokenRefreshAttempt = null;
    _tokenRefreshInFlight = false;
    _currentOpenChatId = '';
    _isManualDisconnect = false;
    _isAppInBackground = false;
    _isSyncingOfflineMessages = false;
    _reconnectAttempts = 0;
    _messageListener = null;
    _messageStatusListener = null;
    _messageWithdrawnListener = null;
    _groupWithdrawResultListener = null;
    _pendingGroupWithdrawMsgId = null;
    _readReceiptListener = null;
    _typingStatusListener = null;
    _friendRequestPushListener = null;
    _friendResponsePushListener = null;
    _friendPresenceListener = null;
    _callSignalingListener = null;
    // resetForTest 标了 @visibleForTesting（防生产误删 DB）；此处为测试专用 reset 调用，抑制跨 library 警告
    // ignore: invalid_use_of_visible_for_testing_member
    await _databaseManager.resetForTest();
  }

  /// 直接向客户端注入原始字节，驱动 receive 侧（去重/幂等/ACK/已读回执）。
  @visibleForTesting
  void dispatchRaw(dynamic bytes) => _onMessage(bytes);

  /// 待发队列长度（断联入队/重连冲刷断言用）。
  @visibleForTesting
  int get pendingSendCount => _pendingSends.length;

  /// 某条消息是否在待发队列中。
  @visibleForTesting
  bool isPending(String clientMsgId) =>
      _pendingSends.containsKey(clientMsgId);

  /// 去重缓存是否命中（接收去重/幂等断言用）。
  @visibleForTesting
  bool messageCacheContains({String? msgId, String? clientMsgId}) {
    if (msgId != null && _messageCache.containsKey('s:$msgId')) return true;
    if (clientMsgId != null && _messageCache.containsKey('c:$clientMsgId')) {
      return true;
    }
    return false;
  }

  /// 去重缓存当前条目数。
  @visibleForTesting
  int get messageCacheSize => _messageCache.length;

  /// CH7W-097：客户端 token 刷新后同步进 SDK。
  ///
  /// 背景：`_token` 固化于 connect()；客户端拦截器/后台刷新换新 token 后，
  /// SDK 上传/下载认证头仍带 connect 时的旧 token → 网关「Token验证失败」
  /// → 图片消息上传 401（CH7W-097 根因）。空串忽略，避免误清已连接会话的 token。
  void updateToken(String token) {
    if (token.isEmpty) return;
    _token = token;
    XZLLLogger.i('🔄 SDK token 已同步更新（上传/下载/WS 认证头共用）');
  }

  /// SEC-31: refreshToken 判定失效（服务端明确拒绝刷新）时回调——
  /// 上层应停止 IM 会话并引导用户重新登录。
  void setTokenInvalidListener(void Function()? listener) {
    _tokenInvalidListener = listener;
  }

  /// SEC-31: token 刷新执行器注入点（默认走真实 HTTP
  /// `{baseUrl}/im-auth/oauth/refresh`；测试注入 fake）。
  /// 返回 null = 服务端明确拒绝（refreshToken 已失效）；
  /// 抛异常 = 网络类可恢复错误；返回 outcome = 刷新成功。
  @visibleForTesting
  Future<XZLLTokenRefreshOutcome?> Function(String refreshToken)?
      refreshTokenOverride;

  /// 测试观察口：当前内部 token（上传/下载/WS 认证头的实际取值）。
  @visibleForTesting
  String get debugToken => _token;

  /// Fix 3: 在数据库初始化后调用，清理上次会话残留的 sending 状态
  /// 跳过正在排队等待重发的消息，它们由 _flushPendingMessages 处理
  Future<void> _cleanStaleSendingMessages() async {
    try {
      XZLLLogger.i('[SDK] 🧹 开始清理残留 sending 状态消息...');
      final pendingIds = _pendingSends.keys.toList();
      await _databaseManager.markStaleSendingAsFailed(excludeClientMsgIds: pendingIds);
      XZLLLogger.i('[SDK] ✅ 清理残留 sending 状态完成（排队中: ${pendingIds.length} 条）');
    } catch (e) {
      XZLLLogger.e('❌ 清理残留sending消息异常: $e');
    }
  }

  /// 连接到IM服务器
  ///
  /// [userId] 用户ID
  /// [token] 访问令牌
  /// [refreshToken] 刷新令牌
  /// [callback] 连接回调
  Future<void> connect(
    String userId,
    String token,
    String refreshToken, {
    XZLLConnectCallback? callback,
    // 仅测试用：注入自定义 WebSocket channel（默认走真实 IOWebSocketChannel.connect）
    WebSocketChannel Function(
      Object url,
      Map<String, String> headers,
      Duration pingInterval,
    )? channelFactory,
  }) async {
    if (_config == null) {
      callback?.call(false, errorMsg: 'SDK未初始化，请先调用 init()');
      return;
    }

    _currentUserId = userId;
    _token = token;
    _refreshToken = refreshToken;

    // ✅ P1-1: 重置手动断开标记，允许后续断网时自动重连
    _isManualDisconnect = false;

    // 重连前先取消旧的subscription
    _streamSubscription?.cancel();
    _streamSubscription = null;

    try {
      XZLLLogger.i('开始连接IM服务器...');
      _updateConnectionStatus(XZLLConnectionStatus.connecting);

      // 初始化数据库
      await _databaseManager.init(userId: userId);

      // Fix 3: 清理上次会话残留的 sending 状态消息
      await _cleanStaleSendingMessages();

      final wsUrl = _config!.getWebSocketUrl(userId);
      final headers = {
        'Connection': 'Upgrade',
        'Upgrade': 'websocket',
        'token': token,
        'uid': userId,
      };

      // ✅ REQ-FIX-009: 重建 channel 前先关闭旧 channel（切换账号/重连时旧 TCP 泄漏，
      // 服务端仍把它当活跃连接收心跳/业务帧，产生僵尸连接）
      await _channel?.sink.close();
      _channel = null;

      // Web 端浏览器 WebSocket 无法携带自定义 header（token/uid 走同源 cookie，
      // 由入口 nginx 注入 header 后转发，服务端 AuthHandler 零改动）；
      // IO 平台保持 IOWebSocketChannel 直连 + header 认证 + ping 保活。
      _channel = (channelFactory ??
              (url, h, p) => kIsWeb
                  ? WebSocketChannel.connect(
                      url is Uri ? url : Uri.parse(url as String))
                  : IOWebSocketChannel.connect(url,
                      headers: h, pingInterval: p))(
          wsUrl, headers, const Duration(seconds: 25));

      // 监听消息
      _streamSubscription = _channel?.stream.listen(
        _onMessage,
        onError: _onError,
        onDone: _onDone,
      );

      // SEC-31: 等待 WS 握手真正完成再报成功。web_socket_channel 的 upgrade
      // 失败（如 AuthHandler 拒绝后直接断连）走异步 completer——不等 ready
      // 的话 connect() 会误报 connected，失败分支（token 刷新分流）永远不触发。
      await _channel!.ready.timeout(const Duration(seconds: 15));

      _updateConnectionStatus(XZLLConnectionStatus.connected);
      XZLLLogger.i('✅ 连接成功');

      // ✅ 连接成功，重置重连相关状态
      _reconnectAttempts = 0;
      _cancelReconnect();

      // ✅ 自动同步离线消息
      syncOfflineMessages();

      // Fix 5: 连接成功后冲刷待发消息队列
      _flushPendingMessages();

      callback?.call(true);
    } catch (e) {
      XZLLLogger.e('❌ 连接失败: $e');
      _updateConnectionStatus(XZLLConnectionStatus.disconnected);

      // ✅ 连接失败，触发自动重连
      _scheduleReconnect();

      callback?.call(false, errorMsg: e.toString());
    }
  }

  /// 断开连接
  void disconnect() {
    XZLLLogger.i('断开连接');
    _isManualDisconnect = true;  // ✅ 标记为手动断开
    _cancelReconnect();  // ✅ 取消重连定时器
    _streamSubscription?.cancel();
    _streamSubscription = null;
    _channel?.sink.close();
    _updateConnectionStatus(XZLLConnectionStatus.disconnected);
  }

  /// 设置应用是否在后台
  ///
  /// 用于优化重连策略，后台时使用更长的重连间隔
  void setAppInBackground(bool inBackground) {
    _isAppInBackground = inBackground;
    if (inBackground) {
      XZLLLogger.i('📱 应用进入后台');
    } else {
      XZLLLogger.i('📱 应用回到前台');
    }
  }

  /// 发送文本消息
  ///
  /// [toUserId] 接收人ID
  /// [content] 消息内容
  /// [replyInfo] 引用回复信息（可选）
  /// [callback] 发送回调
  Future<void> sendTextMessage(
    String toUserId,
    String content, {
    ReplyInfo? replyInfo,
    String? clientMsgId,
    DateTime? timestamp,
    XZLLMessageSendCallback? callback,
  }) async {
    try {
      final effectiveClientMsgId = clientMsgId?.trim().isNotEmpty == true
          ? clientMsgId!.trim()
          : UuidGenerator.generateClientMsgId();
      final chatId = ChatIdUtils.generateC2CChatId(_currentUserId, toUserId);
      final effectiveTimestamp = timestamp ?? DateTime.now();

      // 构建Protobuf消息
      final sendReq = C2CSendReq(
        clientMsgId: ProtoConverterUtil.uuidStringToBytes(effectiveClientMsgId),
        msgId: Int64.ZERO,
        from: ProtoConverterUtil.snowflakeStringToInt64(_currentUserId),
        to: ProtoConverterUtil.snowflakeStringToInt64(toUserId),
        format: 1, // 文本消息
        content: content,
        time: Int64(effectiveTimestamp.millisecondsSinceEpoch),
        replyInfo: replyInfo,
      );

      final protoRequest = ImProtoRequest(
        type: MsgType.C2C_SEND,
        payload: sendReq.writeToBuffer(),
      );

      final bytes = protoRequest.writeToBuffer();

      final message = XZLLIMMessage(
        clientMsgId: effectiveClientMsgId,
        msgId: '',
        fromUserId: _currentUserId,
        toUserId: toUserId,
        content: content,
        type: 1,
        timestamp: effectiveTimestamp,
        status: XZLLMessageStatus.sending,
        chatId: chatId,
        replyToMsgId: replyInfo != null ? ProtoConverterUtil.int64ToSnowflakeString(replyInfo.replyToMsgId) : null,
        replyToContent: replyInfo?.replyToContent,
        replyToUserId: replyInfo != null ? ProtoConverterUtil.int64ToSnowflakeString(replyInfo.replyToUserId) : null,
        replyToNickname: replyInfo?.replyToNickname,
      );

      XZLLLogger.i('[SDK] 📤 sendTextMessage 构建消息: clientMsgId=$effectiveClientMsgId, chatId=$chatId, fromUserId=$_currentUserId, toUserId=$toUserId, content长度=${content.length}, isConnected=$isConnected');

      try {
        final dbResult = await _databaseManager.insertOrUpdateMessage(message);
        XZLLLogger.i('[SDK] 💾 insertOrUpdateMessage 返回: $dbResult (true=新插入, false=合并更新)');
        await _databaseManager.insertOrUpdateConversation(
          userId: _currentUserId,
          targetUserId: toUserId,
          chatId: chatId,
          lastMessage: content,
          lastMsgId: effectiveClientMsgId,
          lastMsgTime: effectiveTimestamp.millisecondsSinceEpoch ~/ 1000,
          lastMsgFormat: 1,
          unreadCount: 0,
        );

        XZLLLogger.i('[SDK] ✅ 消息已保存到本地数据库: clientMsgId=$effectiveClientMsgId, chatId=$chatId');

        // Fix 6: 未连接时入队等待，不再直接拒绝
        if (!isConnected) {
          _enqueuePendingSend(effectiveClientMsgId, chatId);
          XZLLLogger.i('[SDK] 📤 消息已入队等待连接恢复: clientMsgId=$effectiveClientMsgId, chatId=$chatId');
          callback?.call(true, clientMsgId: effectiveClientMsgId, content: content);
          return;
        }

        if (_trySendBytesOrEnqueue(bytes, effectiveClientMsgId, chatId)) {
          XZLLLogger.i('📤 消息已发送: clientMsgId=$effectiveClientMsgId');
        }

        callback?.call(true, clientMsgId: effectiveClientMsgId, content: content);
      } on StateError catch (e) {
        XZLLLogger.e('❌ 数据库未初始化，无法保存消息: $e');
        callback?.call(false, errorMsg: '数据库未初始化: $e');
      } catch (e) {
        XZLLLogger.e('❌ 保存消息到数据库失败: $e');
        await _markMessageFailed(effectiveClientMsgId, chatId);
        callback?.call(false, errorMsg: '本地保存失败: $e');
      }
    } catch (e) {
      XZLLLogger.e('❌ 发送消息失败: $e');
      callback?.call(false, errorMsg: e.toString());
    }
  }

  // ==================== 合并转发 ====================

  /// 合并转发多条消息
  ///
  /// [sourceChatId] 源会话ID
  /// [targetChatId] 目标会话ID
  /// [msgIds] 要转发的消息ID列表
  Future<bool> mergeForwardMessages({
    required String sourceChatId,
    required String targetChatId,
    required List<String> msgIds,
  }) async {
    try {
      if (_config == null) {
        XZLLLogger.e('SDK未初始化');
        return false;
      }
      if (msgIds.isEmpty) {
        XZLLLogger.w('合并转发: 消息ID列表为空');
        return false;
      }

      XZLLLogger.i('🔄 合并转发: source=$sourceChatId, target=$targetChatId, count=${msgIds.length}');

      final uri = Uri.parse('${_config!.baseUrl}/im-business/api/message/merge-forward');
      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'token': _token,
          'uid': _currentUserId,
        },
        body: json.encode({
          'sourceChatId': sourceChatId,
          'targetChatId': targetChatId,
          'msgIds': msgIds,
          'userId': _currentUserId,
        }),
      );

      if (response.statusCode == 200) {
        final jsonData = json.decode(response.body);
        if (jsonData['code'] == 200 || jsonData['code'] == 0) {
          XZLLLogger.i('✅ 合并转发成功');
          return true;
        }
        XZLLLogger.w('⚠️ 合并转发失败: ${jsonData['msg']}');
        return false;
      } else {
        XZLLLogger.e('❌ 合并转发请求失败: ${response.statusCode}');
        return false;
      }
    } catch (e) {
      XZLLLogger.e('❌ 合并转发异常: $e');
      return false;
    }
  }

  // ==================== 多媒体消息发送 ====================

  /// 内部通用：构建并发送媒体类 WebSocket 消息，并保存到本地数据库
  ///
  /// [toUserId] 接收方ID  [format] MsgFormatEnum code  [contentJson] 消息内容JSON字符串
  Future<void> _sendMediaMessage(
    String toUserId,
    int format,
    String contentJson, {
    String? clientMsgId,
    DateTime? timestamp,
    XZLLMessageSendCallback? callback,
  }) async {
    try {
      final effectiveClientMsgId = clientMsgId?.trim().isNotEmpty == true
          ? clientMsgId!.trim()
          : UuidGenerator.generateClientMsgId();
      final chatId = ChatIdUtils.generateC2CChatId(_currentUserId, toUserId);
      final effectiveTimestamp = timestamp ?? DateTime.now();

      final sendReq = C2CSendReq(
        clientMsgId: ProtoConverterUtil.uuidStringToBytes(effectiveClientMsgId),
        msgId: Int64.ZERO,
        from: ProtoConverterUtil.snowflakeStringToInt64(_currentUserId),
        to: ProtoConverterUtil.snowflakeStringToInt64(toUserId),
        format: format,
        content: contentJson,
        time: Int64(effectiveTimestamp.millisecondsSinceEpoch),
      );
      final protoRequest = ImProtoRequest(
        type: MsgType.C2C_SEND,
        payload: sendReq.writeToBuffer(),
      );

      final preview = XZLLMessageType.contentPreview(format, contentJson);
      final message = XZLLIMMessage(
        clientMsgId: effectiveClientMsgId,
        msgId: '',
        fromUserId: _currentUserId,
        toUserId: toUserId,
        content: contentJson,
        type: format,
        timestamp: effectiveTimestamp,
        status: XZLLMessageStatus.sending,
        chatId: chatId,
      );
      try {
        await _databaseManager.insertOrUpdateMessage(message);
        await _databaseManager.insertOrUpdateConversation(
          userId: _currentUserId,
          targetUserId: toUserId,
          chatId: chatId,
          lastMessage: preview,
          lastMsgId: effectiveClientMsgId,
          lastMsgTime: effectiveTimestamp.millisecondsSinceEpoch ~/ 1000,
          lastMsgFormat: format,
          unreadCount: 0,
        );
        XZLLLogger.d('✅ 媒体消息已保存到本地数据库');

        // Fix 6: 未连接时入队等待
        if (!isConnected) {
          _enqueuePendingSend(effectiveClientMsgId, chatId);
          XZLLLogger.i('📤 媒体消息已入队等待连接恢复: $effectiveClientMsgId');
          callback?.call(true, clientMsgId: effectiveClientMsgId, content: contentJson);
          return;
        }

        _channel?.sink.add(protoRequest.writeToBuffer());
        XZLLLogger.i('📤 媒体消息已发送: format=$format, clientMsgId=$effectiveClientMsgId');

        callback?.call(true, clientMsgId: effectiveClientMsgId, content: contentJson);
      } on StateError catch (e) {
        XZLLLogger.e('❌ 数据库未初始化，无法保存媒体消息: $e');
        callback?.call(false, errorMsg: '数据库未初始化: $e');
      } catch (e) {
        XZLLLogger.e('❌ 保存媒体消息到数据库失败: $e');
        await _markMessageFailed(effectiveClientMsgId, chatId);
        callback?.call(false, errorMsg: '本地保存失败: $e');
      }
    } catch (e) {
      XZLLLogger.e('❌ 发送媒体消息失败: $e');
      callback?.call(false, errorMsg: e.toString());
    }
  }

  /// 上传媒体文件到服务器
  ///
  /// 返回后端 MediaUploadResult 的 Map，包含 contentJson / msgFormat / url / fileName / fileSize。
  /// [filePath]   本地文件路径
  /// [type]       消息类型（image/voice/video/file）
  /// [duration]   语音/视频时长（秒），仅 voice/video 有效
  Future<Map<String, dynamic>?> uploadMedia(
    String filePath,
    XZLLMessageType type, {
    int duration = 0,
    void Function(double progress)? onProgress,
  }) async {
    if (kIsWeb) {
      // Web 平台限制：浏览器无 dart:io File，本地路径上传不可用；
      // 媒体发送为 Web 端明确不支持项（多端登录/群@验证不需要），失败语义与 SDK 未初始化一致。
      XZLLLogger.e('Web 端暂不支持发送媒体文件（本地路径上传依赖 dart:io）');
      return null;
    }
    if (_config == null) {
      XZLLLogger.e('SDK未初始化');
      return null;
    }
    try {
      String uploadUrl;
      switch (type) {
        case XZLLMessageType.image:
          uploadUrl = _config!.uploadImageUrl;
          break;
        case XZLLMessageType.voice:
          uploadUrl = _config!.uploadVoiceUrl;
          break;
        case XZLLMessageType.video:
          uploadUrl = _config!.uploadVideoUrl;
          break;
        case XZLLMessageType.file:
          uploadUrl = _config!.uploadFileUrl;
          break;
        default:
          XZLLLogger.e('不支持的上传类型: $type');
          return null;
      }

      final uri = Uri.parse(uploadUrl);
      final multipartFile = await http.MultipartFile.fromPath(
        'file',
        filePath,
        contentType: _guessMediaType(filePath, type),
      );
      final request = http.MultipartRequest('POST', uri)
        ..headers['Authorization'] = 'Bearer $_token'
        ..headers['token'] = _token
        ..headers['uid'] = _currentUserId
        ..files.add(multipartFile);

      // 语音/视频需要传 duration
      if ((type == XZLLMessageType.voice || type == XZLLMessageType.video) && duration > 0) {
        request.fields['duration'] = duration.toString();
      }

      final fileLength = await File(filePath).length();
      XZLLLogger.i('📤 上传媒体文件: type=${type.name}, size=$fileLength, path=$filePath');
      final streamedResponse = await request.send();

      // ✅ 进度回调 + 收集响应体
      final responseBytes = <int>[];
      int totalBytes = 0;
      final contentLength = streamedResponse.contentLength ?? 0;

      await for (final chunk in streamedResponse.stream) {
        responseBytes.addAll(chunk);
        if (onProgress != null && contentLength > 0) {
          totalBytes += chunk.length;
          onProgress(totalBytes / contentLength);
        }
      }

      final responseBody = String.fromCharCodes(responseBytes);

      if (streamedResponse.statusCode == 200) {
        final jsonData = json.decode(responseBody);
        if (jsonData['code'] == 1 || jsonData['code'] == 200) {
          final data = jsonData['data'] as Map<String, dynamic>;
          final currentHost = Uri.parse(_config!.baseUrl).host;
          if (data['url'] is String) {
            data['url'] = (data['url'] as String)
                .replaceAll('http://120.46.85.43', 'http://$currentHost')
                .replaceAll('https://120.46.85.43', 'http://$currentHost');
          }
          if (data['thumbnailUrl'] is String) {
            data['thumbnailUrl'] = (data['thumbnailUrl'] as String)
                .replaceAll('http://120.46.85.43', 'http://$currentHost')
                .replaceAll('https://120.46.85.43', 'http://$currentHost');
          }
          if (data['thumbnail'] is String) {
            data['thumbnail'] = (data['thumbnail'] as String)
                .replaceAll('http://120.46.85.43', 'http://$currentHost')
                .replaceAll('https://120.46.85.43', 'http://$currentHost');
          }
          XZLLLogger.i('✅ 媒体文件上传成功: url=${data['url']}');

          // ✅ 检查缩略图URL，如有则加入返回数据中
          if (data.containsKey('thumbnailUrl') && data['thumbnailUrl'] != null) {
            XZLLLogger.i('📎 检测到缩略图: ${data['thumbnailUrl']}');
          }

          return data;
        } else {
          XZLLLogger.e('❌ 上传失败: ${jsonData['msg']}');
          return null;
        }
      } else {
        XZLLLogger.e('❌ 上传请求失败: ${streamedResponse.statusCode}, body=$responseBody');
        return null;
      }
    } catch (e) {
      XZLLLogger.e('❌ 上传媒体文件异常: $e');
      return null;
    }
  }

  MediaType _guessMediaType(String filePath, XZLLMessageType type) {
    final extension = filePath.contains('.')
        ? filePath.substring(filePath.lastIndexOf('.') + 1).toLowerCase()
        : '';

    switch (type) {
      case XZLLMessageType.image:
        switch (extension) {
          case 'png':
            return MediaType('image', 'png');
          case 'gif':
            return MediaType('image', 'gif');
          case 'webp':
            return MediaType('image', 'webp');
          case 'bmp':
            return MediaType('image', 'bmp');
          case 'jpg':
          case 'jpeg':
          default:
            return MediaType('image', 'jpeg');
        }
      case XZLLMessageType.voice:
        switch (extension) {
          case 'aac':
            return MediaType('audio', 'aac');
          case 'ogg':
            return MediaType('audio', 'ogg');
          case 'wav':
            return MediaType('audio', 'wav');
          case 'amr':
            return MediaType('audio', 'amr');
          case 'm4a':
            return MediaType('audio', 'mp4');
          case 'mp3':
          default:
            return MediaType('audio', 'mpeg');
        }
      case XZLLMessageType.video:
        switch (extension) {
          case 'mov':
            return MediaType('video', 'quicktime');
          case 'avi':
            return MediaType('video', 'x-msvideo');
          case 'mkv':
            return MediaType('video', 'x-matroska');
          case 'mp4':
          default:
            return MediaType('video', 'mp4');
        }
      case XZLLMessageType.file:
      default:
        return MediaType('application', 'octet-stream');
    }
  }

  /// 将 uploadMedia 返回的 thumbnailUrl 注入到 contentJson 中
  /// 服务端生成的 contentJson 可能不含 thumbnailUrl，此处补齐以让接收方可下载缩略图
  String _enrichContentWithThumbnail(Map<String, dynamic> uploadResult) {
    final thumbnailUrl = uploadResult['thumbnailUrl'] as String?;
    if (thumbnailUrl == null || thumbnailUrl.isEmpty) {
      return uploadResult['contentJson'] as String;
    }
    final contentJson = uploadResult['contentJson'] as String;
    try {
      final map = json.decode(contentJson) as Map<String, dynamic>;
      final existing = map['thumbnailUrl'] as String? ?? map['thumbnail'] as String?;
      if (existing == null || existing.isEmpty) {
        map['thumbnailUrl'] = thumbnailUrl;
        XZLLLogger.i('📎 已将 thumbnailUrl 注入 contentJson: $thumbnailUrl');
        return json.encode(map);
      }
    } catch (e) {
      XZLLLogger.w('⚠️ 解析 contentJson 失败，使用原始值: $e');
    }
    return contentJson;
  }

  Future<String> _buildVideoContentJson(
    Map<String, dynamic> videoUploadResult,
    String? thumbnailPath,
  ) async {
    final data = json.decode(videoUploadResult['contentJson'] as String) as Map<String, dynamic>;

    if (thumbnailPath != null && thumbnailPath.isNotEmpty) {
      final thumbnailResult = await uploadMedia(thumbnailPath, XZLLMessageType.image);
      final thumbnailUrl = thumbnailResult?['url'] as String?;
      if (thumbnailUrl != null && thumbnailUrl.isNotEmpty) {
        data['thumbnail'] = thumbnailUrl;
      }
    }

    return json.encode(data);
  }

  /// 发送图片消息
  ///
  /// [toUserId]  接收方ID
  /// [filePath]  本地图片路径
  /// [callback]  发送回调
  Future<void> sendImageMessage(
    String toUserId,
    String filePath, {
    String? clientMsgId,
    DateTime? timestamp,
    XZLLMessageSendCallback? callback,
  }) async {
    final result = await uploadMedia(filePath, XZLLMessageType.image);
    if (result == null) {
      callback?.call(false, errorMsg: '图片上传失败');
      return;
    }
    // 确保 thumbnailUrl 写入 contentJson，让接收方能下载缩略图
    String contentJson = _enrichContentWithThumbnail(result);
    await _sendMediaMessage(toUserId, result['msgFormat'] as int, contentJson,
        clientMsgId: clientMsgId, timestamp: timestamp, callback: callback);
  }

  /// 发送语音消息
  ///
  /// [toUserId]  接收方ID
  /// [filePath]  本地音频路径
  /// [duration]  音频时长（秒）
  /// [callback]  发送回调
  Future<void> sendVoiceMessage(
    String toUserId,
    String filePath, {
    int duration = 0,
    String? clientMsgId,
    DateTime? timestamp,
    XZLLMessageSendCallback? callback,
  }) async {
    final result = await uploadMedia(filePath, XZLLMessageType.voice, duration: duration);
    if (result == null) {
      callback?.call(false, errorMsg: '语音上传失败');
      return;
    }
    await _sendMediaMessage(toUserId, result['msgFormat'] as int, result['contentJson'] as String,
        clientMsgId: clientMsgId, timestamp: timestamp, callback: callback);
  }

  /// 发送视频消息
  ///
  /// [toUserId]  接收方ID
  /// [filePath]  本地视频路径
  /// [duration]  视频时长（秒）
  /// [callback]  发送回调
  Future<void> sendVideoMessage(
    String toUserId,
    String filePath, {
    int duration = 0,
    String? thumbnailPath,
    String? clientMsgId,
    DateTime? timestamp,
    XZLLMessageSendCallback? callback,
  }) async {
    final result = await uploadMedia(filePath, XZLLMessageType.video, duration: duration);
    if (result == null) {
      callback?.call(false, errorMsg: '视频上传失败');
      return;
    }
    final contentJson = await _buildVideoContentJson(result, thumbnailPath);
    await _sendMediaMessage(
      toUserId,
      result['msgFormat'] as int,
      contentJson,
      clientMsgId: clientMsgId,
      timestamp: timestamp,
      callback: callback,
    );
  }

  /// 发送文件消息
  ///
  /// [toUserId]  接收方ID
  /// [filePath]  本地文件路径
  /// [callback]  发送回调
  Future<void> sendFileMessage(
    String toUserId,
    String filePath, {
    String? clientMsgId,
    DateTime? timestamp,
    XZLLMessageSendCallback? callback,
  }) async {
    final result = await uploadMedia(filePath, XZLLMessageType.file);
    if (result == null) {
      callback?.call(false, errorMsg: '文件上传失败');
      return;
    }
    await _sendMediaMessage(toUserId, result['msgFormat'] as int, result['contentJson'] as String,
        clientMsgId: clientMsgId, timestamp: timestamp, callback: callback);
  }

  /// 发送文件消息（通用，支持C2C和群聊）
  ///
  /// [chatId]   会话ID（C2C格式: 100-1-{smaller}-{larger}, 群聊格式: 100-2-{groupId}）
  /// [filePath] 本地文件路径
  /// [fileName] 文件名
  /// [fileSize] 文件大小（字节）
  /// [isGroup]  是否群聊
  /// [onProgress] 上传进度回调
  /// [callback] 发送回调
  Future<void> sendFileMessageEx({
    required String chatId,
    required String filePath,
    required String fileName,
    int fileSize = 0,
    bool isGroup = false,
    void Function(double progress)? onProgress,
    XZLLMessageSendCallback? callback,
  }) async {
    if (_config == null) {
      callback?.call(false, errorMsg: 'SDK未初始化');
      return;
    }

    // 1. 上传文件
    final result = await uploadMedia(filePath, XZLLMessageType.file, onProgress: onProgress);
    if (result == null) {
      callback?.call(false, errorMsg: '文件上传失败');
      return;
    }

    // 2. 构建消息内容
    final url = result['url'] as String? ?? '';
    final contentJson = json.encode({
      'url': url,
      'fileName': fileName,
      'fileSize': fileSize,
      'thumbnailUrl': result['thumbnailUrl'],
    });

    final msgFormat = result['msgFormat'] as int? ?? 6; // 默认file类型

    if (isGroup) {
      // 群聊：从chatId中提取groupId
      final parts = chatId.split('-');
      final groupId = parts.length >= 3 ? parts[2] : '';
      await _sendGroupMediaMessage(groupId, msgFormat, contentJson, callback: callback);
    } else {
      // C2C：从chatId中提取toUserId
      // chatId格式: 100-1-{smallerId}-{largerId}
      final parts = chatId.split('-');
      String toUserId = '';
      if (parts.length >= 4) {
        // 判断哪个是对方
        final id1 = parts[2];
        final id2 = parts[3];
        toUserId = (id1 == _currentUserId) ? id2 : id1;
      }
      if (toUserId.isEmpty) {
        callback?.call(false, errorMsg: '无法从chatId解析toUserId');
        return;
      }
      await _sendMediaMessage(toUserId, msgFormat, contentJson, callback: callback);
    }
  }

  /// 发送位置消息
  ///
  /// 位置消息不需要上传文件，直接构造 JSON 发送（format=3）
  ///
  /// [toUserId]  接收方ID
  /// [latitude]  纬度
  /// [longitude] 经度
  /// [address]   地址描述（可选）
  /// [callback]  发送回调
  Future<void> sendLocationMessage(
    String toUserId, {
    required double latitude,
    required double longitude,
    String address = '',
    XZLLMessageSendCallback? callback,
  }) async {
    final contentJson = json.encode({
      'lat': latitude,
      'lng': longitude,
      'address': address,
    });
    await _sendMediaMessage(toUserId, 3, contentJson, callback: callback);
  }

  /// 发送表情消息
  ///
  /// 表情消息不需要上传文件，直接构造 JSON 发送（format=7）
  ///
  /// [toUserId]   接收方ID
  /// [emojiCode]  表情代码（如 Unicode emoji 或自定义表情标识）
  /// [emojiName]  表情名称（可选）
  /// [emojiUrl]   自定义表情图片URL（可选，用于大表情/贴纸）
  /// [callback]   发送回调
  Future<void> sendEmojiMessage(
    String toUserId, {
    required String emojiCode,
    String emojiName = '',
    String emojiUrl = '',
    XZLLMessageSendCallback? callback,
  }) async {
    final contentJson = json.encode({
      'emojiCode': emojiCode,
      'emojiName': emojiName,
      'emojiUrl': emojiUrl,
    });
    await _sendMediaMessage(toUserId, 7, contentJson, callback: callback);
  }

  /// 发送链接消息
  ///
  /// 链接消息不需要上传文件，直接构造 JSON 发送（format=8）
  ///
  /// [toUserId]   接收方ID
  /// [url]        链接地址
  /// [title]      链接标题
  /// [desc]       链接描述（可选）
  /// [imageUrl]   缩略图URL（可选）
  /// [callback]   发送回调
  Future<void> sendLinkMessage(
    String toUserId, {
    required String url,
    required String title,
    String desc = '',
    String imageUrl = '',
    XZLLMessageSendCallback? callback,
  }) async {
    final contentJson = json.encode({
      'url': url,
      'title': title,
      'desc': desc,
      'imageUrl': imageUrl,
    });
    await _sendMediaMessage(toUserId, 8, contentJson, callback: callback);
  }

  /// @Deprecated 已弃用。已读由 READ_RECEIPT 水位线机制统一处理，不再逐条发 status=4
  @Deprecated('Use sendReadReceipt instead')
  void sendReadAck(
    String clientMsgId,
    String serverMsgId,
    String fromUserId,
    String toUserId,
  ) {
    XZLLLogger.w('sendReadAck 已弃用，请使用 sendReadReceipt');
    // no-op: 已读由 READ_RECEIPT 水位线机制处理
  }

  /// 上下文感知ACK：发送送达确认（status=3）
  /// 已读由 READ_RECEIPT 水位线机制统一处理，不再逐条发 status=4
  void _sendSmartAck(
    String clientMsgId,
    String serverMsgId,
    String fromUserId,
    String toUserId,
    String chatId,
  ) {
    if (!isConnected) {
      XZLLLogger.w('未连接到服务器，无法发送ACK');
      return;
    }

    try {
      // 始终发送送达确认（status=3），已读由 READ_RECEIPT 水位线机制处理
      final ackReq = C2CAckReq(
        clientMsgId: ProtoConverterUtil.uuidStringToBytes(clientMsgId),
        msgId: ProtoConverterUtil.snowflakeStringToInt64(serverMsgId),
        from: ProtoConverterUtil.snowflakeStringToInt64(toUserId), // 注意：发送方和接收方对调
        to: ProtoConverterUtil.snowflakeStringToInt64(fromUserId),
        status: 3, // 送达确认
      );

      final protoRequest = ImProtoRequest(
        type: MsgType.C2C_ACK,
        payload: ackReq.writeToBuffer(),
      );

      final bytes = protoRequest.writeToBuffer();
      _channel?.sink.add(bytes);

      XZLLLogger.i('✓ [送达ACK] 发送完成 - clientMsgId: $clientMsgId, serverMsgId: $serverMsgId');
    } catch (e) {
      XZLLLogger.e('❌ 发送ACK失败: $e');
    }
  }

  // ==================== 会话管理 ====================

  /// 获取当前用户的所有会话
  ///
  /// 返回会话列表，包含最后一条消息、未读数等信息
  Future<List<Map<String, dynamic>>> getConversations() async {
    try {
      final conversations = await _databaseManager.getAllConversations(_currentUserId);
      XZLLLogger.i('📋 获取到 ${conversations.length} 个会话');
      return conversations;
    } catch (e) {
      XZLLLogger.e('❌ 获取会话列表失败: $e');
      return [];
    }
  }

  /// 获取与指定用户的消息记录
  ///
  /// [targetUserId] 目标用户ID
  /// [limit] 每次加载的消息数量，默认50条
  /// [offset] 偏移量，用于分页加载
  Future<List<XZLLIMMessage>> getMessages(
    String targetUserId, {
    int limit = 50,
    int offset = 0,
  }) async {
    try {
      final messages = await _databaseManager.getMessagesBetweenUsers(
        _currentUserId,
        targetUserId,
        limit: limit,
        offset: offset,
      );
      XZLLLogger.i('📨 获取到 ${messages.length} 条消息');
      return messages;
    } catch (e) {
      XZLLLogger.e('❌ 获取消息记录失败: $e');
      return [];
    }
  }

  /// 从服务器拉取消息历史（离线消息）
  ///
  /// [targetUserId] 目标用户ID
  /// [limit] 拉取的消息数量，默认50条
  Future<List<XZLLIMMessage>> fetchMessagesFromServer(
    String targetUserId, {
    int limit = 50,
  }) async {
    try {
      if (_config == null) {
        XZLLLogger.e('SDK未初始化');
        return [];
      }

      final chatId = ChatIdUtils.generateC2CChatId(_currentUserId, targetUserId);
      XZLLLogger.i('🔄 从服务器拉取消息历史: chatId=$chatId, limit=$limit');
      final messages = await fetchC2CHistory(
        chatId: chatId,
        pageSize: limit,
        reverse: true,
      );
      XZLLLogger.i('✅ 从服务器拉取到 ${messages.length} 条消息');
      return messages;
    } catch (e) {
      XZLLLogger.e('❌ 拉取消息异常: $e');
      return [];
    }
  }

  /// 本地消息搜索（按关键词模糊匹配content字段）
  ///
  /// [keyword] 搜索关键词
  /// [limit] 返回条数限制，默认50
  Future<List<XZLLIMMessage>> searchMessagesLocal(String keyword, {int limit = 50}) async {
    try {
      return await _databaseManager.searchMessagesLocal(keyword, limit: limit);
    } catch (e) {
      XZLLLogger.e('❌ 本地消息搜索失败: $e');
      return [];
    }
  }

  /// 设置/取消消息收藏
  ///
  /// [msgId] 消息ID（serverMsgId）
  /// [favorite] true=收藏, false=取消收藏
  Future<void> setMessageFavorite(String msgId, bool favorite) async {
    try {
      await _databaseManager.updateMessageFavorite(msgId, favorite);
      XZLLLogger.i('${favorite ? "⭐" : "☆"} 消息收藏状态更新: $msgId -> $favorite');
    } catch (e) {
      XZLLLogger.e('❌ 更新消息收藏状态失败: $e');
    }
  }

  /// 获取收藏的消息列表
  ///
  /// [limit] 返回条数限制，默认50
  /// [offset] 偏移量
  Future<List<XZLLIMMessage>> getFavoriteMessages({int limit = 50, int offset = 0}) async {
    try {
      return await _databaseManager.getFavoriteMessages(limit: limit, offset: offset);
    } catch (e) {
      XZLLLogger.e('❌ 获取收藏消息失败: $e');
      return [];
    }
  }

  /// 获取本地群通话 CALL 消息（feat-call-group 8.2）
  ///
  /// type=12 且带 groupId 的群消息，按时间倒序；用于通话历史/未接红点补齐被邀成员的群通话记录。
  /// [limit] 返回条数限制，默认100
  Future<List<XZLLIMMessage>> getGroupCallMessages({int limit = 100}) async {
    try {
      return await _databaseManager.getGroupCallMessages(limit: limit);
    } catch (e) {
      XZLLLogger.e('❌ 获取群通话消息失败: $e');
      return [];
    }
  }

  /// 同步离线消息
  ///
  /// 在连接成功后自动调用，拉取所有会话的离线消息
  Future<void> syncOfflineMessages() async {
    if (_isSyncingOfflineMessages) {
      XZLLLogger.i('ℹ️ 离线消息同步进行中，跳过重复触发');
      return;
    }

    _isSyncingOfflineMessages = true;
    try {
      XZLLLogger.i('🔄 开始同步离线消息...');

      // 获取所有会话
      final conversations = await getConversations();

      // 为每个会话拉取最近的离线消息
      for (final conv in conversations) {
        final chatType = conv['chatType'] as int?;
        final chatId = conv['chatId'] as String?;

        if (chatType == 2 && chatId != null && chatId.isNotEmpty) {
          // 群聊：使用群聊历史接口
          await fetchGroupHistory(chatId: chatId, pageSize: 50);
        } else {
          // C2C：使用单聊历史接口
          final targetUserId = conv['targetUserId'] as String?;
          if (targetUserId != null && targetUserId.isNotEmpty) {
            await fetchMessagesFromServer(targetUserId, limit: 50);
          }
        }
      }

      XZLLLogger.i('✅ 离线消息同步完成');

      // 通知上层：离线消息同步完成，UI需要刷新会话列表和聊天页
      _offlineSyncController?.add(true);
    } catch (e) {
      XZLLLogger.e('❌ 同步离线消息失败: $e');
    } finally {
      _isSyncingOfflineMessages = false;
    }
  }

  // ==================== 历史消息拉取（多设备同步） ====================

  /// 拉取C2C历史消息
  ///
  /// [chatId]     会话ID（格式: 100-1-{smallerId}-{largerId}）
  /// [lastMsgId]  最后一条消息ID（用于分页，为空则拉取最新）
  /// [pageSize]   每页数量，默认50
  /// [includeAnchor] true 时把 lastMsgId 指向的锚点消息补进本页（引用跳转场景，
  ///                 与群聊 fetchGroupHistory 同构；服务端不占分页额度）
  Future<List<XZLLIMMessage>> fetchC2CHistory({
    required String chatId,
    String? lastMsgId,
    int pageSize = 50,
    bool reverse = true,
    bool includeAnchor = false,
  }) async {
    try {
      if (_config == null) {
        XZLLLogger.e('SDK未初始化');
        return [];
      }

      XZLLLogger.i('🔄 拉取C2C历史消息: chatId=$chatId, lastMsgId=$lastMsgId, pageSize=$pageSize, includeAnchor=$includeAnchor');

      final uri = Uri.parse(_config!.chatHistoryUrl);
      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $_token',
          'token': _token,
          'uid': _currentUserId,
        },
        body: json.encode({
          'chatId': chatId,
          'lastMsgId': lastMsgId,
          'pageSize': pageSize,
          'userId': _currentUserId,
          'reverse': reverse,
          'includeAnchor': includeAnchor,
        }),
      );

      if (response.statusCode == 200) {
        final jsonData = json.decode(response.body);
        final code = jsonData['code'];
        if (code == 200 || code == 1 || code == 0) {
          final data = jsonData['data'] as Map<String, dynamic>?;
          final messagesJson = (data?['data'] ?? data?['messages']) as List<dynamic>? ?? [];
          XZLLLogger.i('[SDK] 🌐 fetchC2CHistory 服务端返回 ${messagesJson.length} 条消息');

          final messages = <XZLLIMMessage>[];
          for (final msgJson in messagesJson) {
            try {
              final reply = _parseReplyInfoFromJson(msgJson);
              final message = XZLLIMMessage(
                clientMsgId: msgJson['clientMsgId'] ?? '',
                msgId: msgJson['msgId']?.toString() ?? '',
                fromUserId: msgJson['fromUserId']?.toString() ?? '',
                toUserId: msgJson['toUserId']?.toString() ?? '',
                content: msgJson['content'] ?? msgJson['msgContent'] ?? '',
                type: msgJson['msgFormat'] ?? 1,
                timestamp: DateTime.fromMillisecondsSinceEpoch(
                  msgJson['createTime'] ?? msgJson['msgCreateTime'] ?? 0,
                ),
                status: (msgJson['withdrawFlag'] == 1)
                    ? XZLLMessageStatus.withdraw
                    : _parseMessageStatus(msgJson['msgStatus']),
                chatId: chatId, // 强制使用客户端生成的 chatId，确保 DB 查询一致
                groupId: msgJson['groupId']?.toString(),
                replyToMsgId: reply.msgId,
                replyToContent: reply.content,
                replyToUserId: reply.userId,
                replyToNickname: reply.nickname,
              );
              XZLLLogger.d('[SDK]   解析消息: clientMsgId=${message.clientMsgId}, msgId=${message.msgId}, fromUserId=${message.fromUserId}, type=${message.type}, status=${message.status.code}');
              messages.add(message);
            } catch (e) {
              XZLLLogger.e('[SDK] ❌ 解析C2C历史消息失败: $e');
            }
          }

          // 批量存入本地DB（去重）
          final inserted = await _databaseManager.insertMessagesIfNotExist(messages);
          XZLLLogger.i('[SDK] ✅ C2C历史消息拉取完成: total=${messages.length}, newlyInserted=$inserted');

          // 用最新消息更新会话表（避免推送丢失时会话列表过时）
          if (messages.isNotEmpty) {
            final latest = messages.last;
            final toUserId = (latest.fromUserId == _currentUserId) ? latest.toUserId : latest.fromUserId;
            await _databaseManager.insertOrUpdateConversation(
              userId: _currentUserId,
              targetUserId: toUserId,
              chatId: chatId,
              lastMessage: latest.contentPreview,
              lastMsgId: latest.msgId.isNotEmpty ? latest.msgId : latest.clientMsgId,
              lastMsgTime: latest.timestamp.millisecondsSinceEpoch ~/ 1000,
              lastMsgFormat: latest.type,
              unreadCount: 0,
            );
          }

          // 异步预下载媒体文件
          for (final msg in messages) {
            _mediaDownloadManager.enqueueForMessage(msg);
          }
          return messages;
        } else {
          XZLLLogger.e('❌ 拉取C2C历史消息失败: ${jsonData['msg']}');
          return [];
        }
      } else {
        XZLLLogger.e('❌ 拉取C2C历史消息请求失败: ${response.statusCode}');
        return [];
      }
    } catch (e) {
      XZLLLogger.e('❌ 拉取C2C历史消息异常: $e');
      return [];
    }
  }

  /// 按会话ID读取本地消息。
  Future<List<XZLLIMMessage>> getMessagesByChatId(
    String chatId, {
    int limit = 50,
    int offset = 0,
  }) async {
    try {
      XZLLLogger.i('[SDK] 📋 getMessagesByChatId: chatId=$chatId, limit=$limit, offset=$offset');
      final result = await _databaseManager.getMessagesByChatId(
        chatId,
        limit: limit,
        offset: offset,
      );
      XZLLLogger.i('[SDK] 📋 getMessagesByChatId 返回 ${result.length} 条消息');
      return result;
    } catch (e) {
      XZLLLogger.e('[SDK] ❌ 根据chatId获取本地消息失败: $e');
      return [];
    }
  }

  /// 根据会话ID获取最新的本地消息（时间倒序）
  Future<List<XZLLIMMessage>> getLatestMessagesByChatId(
    String chatId, {
    int limit = 50,
  }) async {
    try {
      final result = await _databaseManager.getLatestMessagesByChatId(
        chatId,
        limit: limit,
      );
      XZLLLogger.i('[SDK] 📋 getLatestMessagesByChatId 返回 ${result.length} 条消息');
      return result;
    } catch (e) {
      XZLLLogger.e('[SDK] ❌ 获取最新本地消息失败: $e');
      return [];
    }
  }

  /// 清空指定会话的本地聊天记录（走查 7 轮，仅清自己视角）。
  /// 删除本地 messages 并重置会话 lastMessage/unreadCount（不删会话行）；
  /// 服务端漫游清理由调用方另行调清空接口（水位过滤）。
  Future<bool> clearChatHistory(String chatId) async {
    try {
      await _databaseManager.clearMessagesByChatId(
        chatId,
        userId: _currentUserId,
      );
      XZLLLogger.i('[SDK] 🗑️ clearChatHistory 完成: chatId=$chatId');
      return true;
    } catch (e) {
      XZLLLogger.e('[SDK] ❌ 清空会话本地记录失败: $e');
      return false;
    }
  }

  /// 拉取群聊历史消息
  ///
  /// [chatId]     会话ID（格式: 100-2-{groupId}）
  /// [lastMsgId]  最后一条消息ID（用于分页，为空则拉取最新）
  /// [pageSize]   每页数量，默认50
  /// [includeAnchor] true 时把 lastMsgId 指向的锚点消息补进本页头部
  ///   （跳转定位：分页游标默认排除锚点本身，无副本时目标消息进不了列表）
  Future<List<XZLLIMMessage>> fetchGroupHistory({
    required String chatId,
    String? lastMsgId,
    int pageSize = 50,
    bool reverse = true,
    bool includeAnchor = false,
  }) async {
    try {
      if (_config == null) {
        XZLLLogger.e('SDK未初始化');
        return [];
      }

      XZLLLogger.i('🔄 拉取群聊历史消息: chatId=$chatId, lastMsgId=$lastMsgId, pageSize=$pageSize, reverse=$reverse, includeAnchor=$includeAnchor');

      // 从chatId中提取groupId
      final parts = chatId.split('-');
      final groupId = parts.length >= 3 ? parts[2] : '';

      // 服务端 @RequestParam 要求参数在 query string 中，不是 JSON body
      final baseUri = Uri.parse(_config!.groupHistoryUrl);
      final queryParams = Map<String, String>.from(baseUri.queryParameters)
        ..addAll(groupHistoryQueryParams(
          chatId: chatId,
          lastMsgId: lastMsgId,
          pageSize: pageSize,
          reverse: reverse,
          includeAnchor: includeAnchor,
        ));

      final uri = baseUri.replace(queryParameters: queryParams);
      XZLLLogger.d('🔄 群历史请求URL: $uri');
      final httpClient = XZLLIMClient.debugHttpClient ?? http.Client();
      late http.Response response;
      try {
        response = await httpClient.post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $_token',
            'token': _token,
            'uid': _currentUserId,
          },
        );
      } finally {
        if (XZLLIMClient.debugHttpClient == null) httpClient.close();
      }
      XZLLLogger.d('🔄 群历史响应: statusCode=${response.statusCode}, bodyLength=${response.body.length}, body=${response.body.length > 500 ? response.body.substring(0, 500) : response.body}');

      if (response.statusCode == 200) {
        if (response.body.isEmpty) {
          XZLLLogger.e('❌ 群历史响应body为空，可能网关未正确路由到im-business服务');
          return [];
        }
        final jsonData = json.decode(response.body);
        final code = jsonData['code'];
        if (code == 200 || code == 1 || code == 0) {
          final data = jsonData['data'] as Map<String, dynamic>?;
          final messagesJson = historyMessagesFromData(data) ?? [];

          final messages = <XZLLIMMessage>[];
          for (final msgJson in messagesJson) {
            try {
              final reply = _parseReplyInfoFromJson(msgJson);
              final message = XZLLIMMessage(
                clientMsgId: msgJson['clientMsgId'] ?? '',
                msgId: msgJson['msgId']?.toString() ?? '',
                fromUserId: msgJson['fromUserId']?.toString() ?? '',
                toUserId: msgJson['toUserId']?.toString() ?? '',
                content: historyMessageContent(msgJson),
                type: msgJson['msgFormat'] ?? 1,
                timestamp: DateTime.fromMillisecondsSinceEpoch(msgJson['createTime'] ?? 0),
                status: (msgJson['withdrawFlag'] == 1)
                    ? XZLLMessageStatus.withdraw
                    : _parseMessageStatus(msgJson['msgStatus']),
                chatId: chatId, // 强制使用客户端生成的 chatId，确保 DB 查询一致
                groupId: msgJson['groupId']?.toString(),
                replyToMsgId: reply.msgId,
                replyToContent: reply.content,
                replyToUserId: reply.userId,
                replyToNickname: reply.nickname,
                readCount: msgJson['readCount'] as int?,
                fromNickname: msgJson['fromNickname']?.toString(),
                fromAvatar: msgJson['fromAvatar']?.toString(),
              );
              messages.add(message);
            } catch (e) {
              XZLLLogger.e('解析群聊历史消息失败: $e');
            }
          }

          // 批量存入本地DB（去重）
          final inserted = await _databaseManager.insertMessagesIfNotExist(messages);
          XZLLLogger.i('✅ 群聊历史消息拉取完成: total=${messages.length}, newlyInserted=$inserted');

          // 用最新消息更新会话表
          if (messages.isNotEmpty && groupId.isNotEmpty) {
            final latest = messages.last;
            await _databaseManager.insertOrUpdateConversation(
              userId: _currentUserId,
              targetUserId: groupId,
              chatId: chatId,
              lastMessage: latest.contentPreview,
              lastMsgId: latest.msgId.isNotEmpty ? latest.msgId : latest.clientMsgId,
              lastMsgTime: latest.timestamp.millisecondsSinceEpoch ~/ 1000,
              lastMsgFormat: latest.type,
              unreadCount: 0,
              chatType: ChatIdUtils.chatTypeGroup,
              groupId: groupId,
            );
          }

          // 异步预下载媒体文件
          for (final msg in messages) {
            _mediaDownloadManager.enqueueForMessage(msg);
          }
          return messages;
        } else {
          XZLLLogger.e('❌ 拉取群聊历史消息失败: ${jsonData['msg']}');
          return [];
        }
      } else {
        XZLLLogger.e('❌ 拉取群聊历史消息请求失败: ${response.statusCode}');
        return [];
      }
    } catch (e) {
      XZLLLogger.e('❌ 拉取群聊历史消息异常: $e');
      return [];
    }
  }

  /// 群已读增量查询（feat-group-read-count-refresh）。
  /// 按 msgId 区间批量返回每条消息的最新 readCount，供已读回执/进群对齐时增量刷新。
  /// 返回 data.readCounts: [{msgId, readCount}]（升序）。
  Future<List<Map<String, dynamic>>> fetchGroupReadCounts({
    required String chatId,
    required String fromMsgId,
    required String toMsgId,
  }) async {
    try {
      if (_config == null) {
        XZLLLogger.e('SDK未初始化');
        return [];
      }
      final baseUri = Uri.parse(_config!.groupReadCountsUrl);
      final queryParams = Map<String, String>.from(baseUri.queryParameters)
        ..addAll({
          'chatId': chatId,
          'fromMsgId': fromMsgId,
          'toMsgId': toMsgId,
        });
      final uri = baseUri.replace(queryParameters: queryParams);

      final httpClient = XZLLIMClient.debugHttpClient ?? http.Client();
      late http.Response response;
      try {
        response = await httpClient.post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $_token',
            'token': _token,
            'uid': _currentUserId,
          },
        );
      } finally {
        if (XZLLIMClient.debugHttpClient == null) httpClient.close();
      }

      if (response.statusCode == 200) {
        final jsonData = json.decode(response.body);
        final code = jsonData['code'];
        if (code == 200 || code == 1 || code == 0) {
          final data = jsonData['data'] as Map<String, dynamic>?;
          final list = data?['readCounts'] as List<dynamic>? ?? [];
          return list
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
        }
      }
      return [];
    } catch (e) {
      XZLLLogger.e('❌ 拉取群已读增量失败: $e');
      return [];
    }
  }

  /// 更新单条消息的群已读人数快照（进群对齐后落库，重进会话不闪烁）。
  Future<void> updateMessageReadCount(String chatId, String msgId, int readCount) async {
    await _databaseManager.updateMessageReadCount(chatId, msgId, readCount);
  }

  /// 群成员本地缓存（进群首帧直接渲染，避免头像/昵称闪烁）。
  Future<void> saveGroupMembers(String groupId, List<Map<String, dynamic>> members) async {
    await _databaseManager.upsertGroupMembers(groupId, members);
    // 成员名单变化（退群/改名/缓存剪枝）→ 失效昵称缓存，下次查询重读 DB
    _memberNicknameCache.remove(groupId);
  }

  Future<List<Map<String, dynamic>>> getCachedGroupMembers(String groupId) async {
    return _databaseManager.getGroupMembersByGroupId(groupId);
  }

  /// 群成员昵称内存缓存（groupId → userId → nickname）：群推送入库补
  /// fromNickname 用，避免每条群消息查一次 DB。saveGroupMembers 时刷新。
  final Map<String, Map<String, String>> _memberNicknameCache = {};

  /// 查本地成员缓存中某成员的昵称（未加载过则读一次 DB 并缓存）。
  Future<String?> _cachedMemberNickname(String groupId, String userId) async {
    var cache = _memberNicknameCache[groupId];
    if (cache == null) {
      final members = await _databaseManager.getGroupMembersByGroupId(groupId);
      cache = {
        for (final m in members)
          if ((m['userId']?.toString() ?? '').isNotEmpty)
            m['userId'].toString(): (m['nickname']?.toString() ?? ''),
      };
      _memberNicknameCache[groupId] = cache;
    }
    final nickname = cache[userId];
    return (nickname == null || nickname.isEmpty) ? null : nickname;
  }

  /// 会话展示信息（昵称/头像）批量落盘（走查反馈：冷启动首帧完整形态，
  /// 服务端回来只做静默校准——微信式体验）。
  /// [items] 元素字段：chatId / targetUserName / targetUserAvatar，空值不覆盖。
  Future<void> updateConversationDisplayInfo(
    String userId,
    List<Map<String, String>> items,
  ) async {
    await _databaseManager.updateConversationDisplayInfo(userId, items);
  }

  /// 拉取群消息已读/未读详情（feat-group-read-count，钉钉模式详情页）。
  /// 返回服务端 data：{readCount, unreadCount, memberCount, readUsers:[{userId,nickname}], unreadUsers:[...]}
  Future<Map<String, dynamic>?> fetchGroupReadDetail({
    required String chatId,
    required String msgId,
  }) async {
    try {
      if (_config == null) {
        XZLLLogger.e('SDK未初始化');
        return null;
      }
      final baseUri = Uri.parse(_config!.groupReadDetailUrl);
      final queryParams = Map<String, String>.from(baseUri.queryParameters);
      queryParams['chatId'] = chatId;
      queryParams['msgId'] = msgId;
      final uri = baseUri.replace(queryParameters: queryParams);
      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $_token',
          'token': _token,
          'uid': _currentUserId,
        },
      );
      if (response.statusCode == 200 && response.body.isNotEmpty) {
        final jsonData = json.decode(response.body);
        final code = jsonData['code'];
        if (code == 200 || code == 1 || code == 0) {
          return jsonData['data'] as Map<String, dynamic>?;
        }
      }
      XZLLLogger.e('❌ 拉取群消息已读详情失败: statusCode=${response.statusCode}');
      return null;
    } catch (e) {
      XZLLLogger.e('❌ 拉取群消息已读详情异常: $e');
      return null;
    }
  }

  /// 解析消息状态
  XZLLMessageStatus _parseMessageStatus(dynamic status) {
    if (status == null) return XZLLMessageStatus.unRead;
    final statusCode = status is int ? status : int.tryParse(status.toString()) ?? 0;
    switch (statusCode) {
      case 1:
        return XZLLMessageStatus.serverReceived;
      case 3:
        return XZLLMessageStatus.unRead;
      case 4:
        return XZLLMessageStatus.readed;
      case 5:
        return XZLLMessageStatus.withdraw;
      default:
        return XZLLMessageStatus.unRead;
    }
  }

  /// 从HTTP响应JSON中提取引用回复字段
  ///
  /// 服务端返回格式: { ..., "replyInfo": { "replyMsgId": "...", "replyFrom": "...", "replyContent": "...", "replyFromNickname": "..." } }
  ({String? msgId, String? content, String? userId, String? nickname}) _parseReplyInfoFromJson(Map<String, dynamic> msgJson) {
    final replyInfo = msgJson['replyInfo'];
    if (replyInfo is Map<String, dynamic>) {
      return (
        msgId: replyInfo['replyMsgId']?.toString(),
        content: replyInfo['replyContent']?.toString(),
        userId: replyInfo['replyFrom']?.toString(),
        nickname: replyInfo['replyFromNickname']?.toString(),
      );
    }
    return (msgId: null, content: null, userId: null, nickname: null);
  }

  /// 更新会话未读数
  ///
  /// [chatId] 会话ID（C2C格式: 100-1-{smallerId}-{largerId}, 群聊格式: 100-2-{groupId}）
  /// [unreadCount] 未读消息数
  Future<void> updateConversationUnreadCount(
    String chatId,
    int unreadCount,
  ) async {
    try {
      await _databaseManager.updateConversationUnreadCount(
        _currentUserId,
        chatId,
        unreadCount,
      );
      XZLLLogger.d('✅ 会话未读数已更新: chatId=$chatId -> $unreadCount');
    } catch (e) {
      XZLLLogger.e('❌ 更新会话未读数失败: $e');
    }
  }

  /// CH7W-069：清除 [有人@我] 标记（进入会话加载完成/长按标已读时调用）
  Future<void> clearAtMeFlag(String chatId) async {
    try {
      await _databaseManager.clearAtMeFlag(_currentUserId, chatId);
      XZLLLogger.d('✅ [有人@我] 标记已清除: chatId=$chatId');
    } catch (e) {
      XZLLLogger.e('❌ 清除 [有人@我] 标记失败: $e');
    }
  }

  /// 清空当前用户的所有数据
  ///
  /// 用于用户退出登录时清理本地数据
  Future<void> clearUserData() async {
    try {
      await _databaseManager.clearUserData();
      await _mediaDownloadManager.clearCache();
      XZLLLogger.i('🗑️ 用户数据已清空');
    } catch (e) {
      XZLLLogger.e('❌ 清空用户数据失败: $e');
    }
  }

  // ==================== 好友管理 ====================

  /// 获取好友列表
  ///
  /// 返回好友列表，包含好友的用户信息
  Future<List<XZLLIMUser>> getFriendList() async {
    try {
      if (_config == null) {
        XZLLLogger.e('SDK未初始化');
        return [];
      }

      final url = _config!.friendListUrl;
      XZLLLogger.i('👥 获取好友列表');

      final response = await http.get(
        Uri.parse(url),
        headers: {
          'token': _token,
          'uid': _currentUserId,
          'Content-Type': 'application/json',
        },
      );

      if (response.statusCode == 200) {
        final jsonData = json.decode(response.body);
        final data = jsonData['data'] as List<dynamic>? ?? [];

        final friends = data.map((friendJson) => XZLLIMUser(
          id: friendJson['friendId']?.toString() ?? '',
          username: friendJson['friendName'] ?? '',
          nickname: friendJson['friendName'] ?? '',
          avatar: friendJson['friendAvatar'] ?? '',
        )).toList();

        XZLLLogger.i('✅ 获取到 ${friends.length} 个好友');
        return friends;
      } else {
        XZLLLogger.e('❌ 获取好友列表失败: ${response.statusCode}');
        return [];
      }
    } catch (e) {
      XZLLLogger.e('❌ 获取好友列表异常: $e');
      return [];
    }
  }

  /// 搜索用户
  ///
  /// [keyword] 搜索关键词（用户ID或用户名）
  Future<List<XZLLIMUser>> searchUser(String keyword) async {
    try {
      if (_config == null) {
        XZLLLogger.e('SDK未初始化');
        return [];
      }

      final url = '${_config!.searchUserUrl}?keyword=$keyword';
      XZLLLogger.i('🔍 搜索用户: $keyword');

      final response = await http.get(
        Uri.parse(url),
        headers: {
          'token': _token,
          'uid': _currentUserId,
          'Content-Type': 'application/json',
        },
      );

      if (response.statusCode == 200) {
        final jsonData = json.decode(response.body);
        final data = jsonData['data'] as List<dynamic>? ?? [];

        final users = data.map((userJson) => XZLLIMUser(
          id: userJson['userId']?.toString() ?? '',
          username: userJson['username'] ?? '',
          nickname: userJson['username'] ?? '',
          avatar: userJson['avatar'] ?? '',
        )).toList();

        XZLLLogger.i('✅ 搜索到 ${users.length} 个用户');
        return users;
      } else {
        XZLLLogger.e('❌ 搜索用户失败: ${response.statusCode}');
        return [];
      }
    } catch (e) {
      XZLLLogger.e('❌ 搜索用户异常: $e');
      return [];
    }
  }

  /// 发送好友请求
  ///
  /// [toUserId] 目标用户ID
  /// [requestMessage] 请求消息
  Future<bool> sendFriendRequest(String toUserId, String requestMessage) async {
    try {
      if (_config == null) {
        XZLLLogger.e('SDK未初始化');
        return false;
      }

      final url = _config!.addFriendUrl;
      XZLLLogger.i('📤 发送好友请求: $toUserId');

      final response = await http.post(
        Uri.parse(url),
        headers: {
          'token': _token,
          'uid': _currentUserId,
          'Content-Type': 'application/json',
        },
        body: json.encode({
          'toUserId': toUserId,
          'requestMessage': requestMessage,
        }),
      );

      if (response.statusCode == 200) {
        final jsonData = json.decode(response.body);
        if (jsonData['code'] == 200) {
          XZLLLogger.i('✅ 好友请求已发送');
          return true;
        } else {
          XZLLLogger.e('❌ 发送好友请求失败: ${jsonData['msg']}');
          return false;
        }
      } else {
        XZLLLogger.e('❌ 发送好友请求失败: ${response.statusCode}');
        return false;
      }
    } catch (e) {
      XZLLLogger.e('❌ 发送好友请求异常: $e');
      return false;
    }
  }

  /// 获取好友请求列表
  ///
  /// 返回收到的好友请求列表
  Future<List<Map<String, dynamic>>> getFriendRequestList() async {
    try {
      if (_config == null) {
        XZLLLogger.e('SDK未初始化');
        return [];
      }

      final url = _config!.friendRequestListUrl;
      XZLLLogger.i('📬 获取好友请求列表');

      final response = await http.get(
        Uri.parse(url),
        headers: {
          'token': _token,
          'uid': _currentUserId,
          'Content-Type': 'application/json',
        },
      );

      if (response.statusCode == 200) {
        final jsonData = json.decode(response.body);
        final data = jsonData['data'] as List<dynamic>? ?? [];

        XZLLLogger.i('✅ 获取到 ${data.length} 个好友请求');
        return data.cast<Map<String, dynamic>>();
      } else {
        XZLLLogger.e('❌ 获取好友请求列表失败: ${response.statusCode}');
        return [];
      }
    } catch (e) {
      XZLLLogger.e('❌ 获取好友请求列表异常: $e');
      return [];
    }
  }

  /// 处理好友请求
  ///
  /// [requestId] 请求ID
  /// [accept] 是否同意（true=同意，false=拒绝）
  Future<bool> handleFriendRequest(String requestId, bool accept) async {
    try {
      if (_config == null) {
        XZLLLogger.e('SDK未初始化');
        return false;
      }

      final url = _config!.handleFriendRequestUrl;
      XZLLLogger.i('📝 处理好友请求: $requestId, ${accept ? "同意" : "拒绝"}');

      final response = await http.post(
        Uri.parse(url),
        headers: {
          'token': _token,
          'uid': _currentUserId,
          'Content-Type': 'application/json',
        },
        body: json.encode({
          'requestId': requestId,
          'status': accept ? 1 : 2, // 1=同意, 2=拒绝
        }),
      );

      if (response.statusCode == 200) {
        final jsonData = json.decode(response.body);
        if (jsonData['code'] == 200) {
          XZLLLogger.i('✅ 好友请求已处理');
          return true;
        } else {
          XZLLLogger.e('❌ 处理好友请求失败: ${jsonData['msg']}');
          return false;
        }
      } else {
        XZLLLogger.e('❌ 处理好友请求失败: ${response.statusCode}');
        return false;
      }
    } catch (e) {
      XZLLLogger.e('❌ 处理好友请求异常: $e');
      return false;
    }
  }

  /// 删除好友
  ///
  /// [friendUserId] 好友用户ID
  Future<bool> deleteFriend(String friendUserId) async {
    try {
      if (_config == null) {
        XZLLLogger.e('SDK未初始化');
        return false;
      }

      final url = _config!.deleteFriendUrl;
      XZLLLogger.i('🗑️ 删除好友: $friendUserId');

      final response = await http.post(
        Uri.parse(url),
        headers: {
          'token': _token,
          'uid': _currentUserId,
          'Content-Type': 'application/json',
        },
        body: json.encode({
          'friendUserId': friendUserId,
        }),
      );

      if (response.statusCode == 200) {
        final jsonData = json.decode(response.body);
        if (jsonData['code'] == 200) {
          XZLLLogger.i('✅ 好友已删除');
          return true;
        } else {
          XZLLLogger.e('❌ 删除好友失败: ${jsonData['msg']}');
          return false;
        }
      } else {
        XZLLLogger.e('❌ 删除好友失败: ${response.statusCode}');
        return false;
      }
    } catch (e) {
      XZLLLogger.e('❌ 删除好友异常: $e');
      return false;
    }
  }

  /// 获取当前用户ID
  String get currentUserId => _currentUserId;

  /// 获取数据库管理器（用于高级操作）
  XZLLDatabaseManager get databaseManager => _databaseManager;

  /// 同步会话到本地数据库（供 Client 层跨设备同步时使用）
  ///
  /// 封装 databaseManager.insertOrUpdateConversation，避免外部直接访问内部实现
  Future<void> syncConversationToLocal({
    required String targetUserId,
    required String chatId,
    String? lastMessage,
    String? lastMsgId,
    int? lastMsgTime,
    int lastMsgFormat = 1,
    int unreadCount = 0,
    int chatType = 1,
    String? groupId,
    String? groupName,
  }) async {
    await _databaseManager.insertOrUpdateConversation(
      userId: _currentUserId,
      targetUserId: targetUserId,
      chatId: chatId,
      lastMessage: lastMessage,
      lastMsgId: lastMsgId,
      lastMsgTime: lastMsgTime,
      lastMsgFormat: lastMsgFormat,
      unreadCount: unreadCount,
      chatType: chatType,
      groupId: groupId,
      groupName: groupName,
    );
  }


  /// 撤回消息
  ///
  /// [msgId] 消息ID
  /// [fromUserId] 发送人ID
  /// [toUserId] 接收人ID
  void withdrawMessage(
    String msgId,
    String fromUserId,
    String toUserId,
  ) {
    if (!isConnected) {
      XZLLLogger.w('未连接到服务器，无法撤回消息');
      return;
    }

    try {
      final withdrawReq = C2CWithdrawReq(
        msgId: ProtoConverterUtil.snowflakeStringToInt64(msgId),
        from: ProtoConverterUtil.snowflakeStringToInt64(fromUserId),
        to: ProtoConverterUtil.snowflakeStringToInt64(toUserId),
      );

      final protoRequest = ImProtoRequest(
        type: MsgType.C2C_WITHDRAW,
        payload: withdrawReq.writeToBuffer(),
      );

      final bytes = protoRequest.writeToBuffer();
      _channel?.sink.add(bytes);

      XZLLLogger.i('✓ 消息撤回请求已发送: msgId=$msgId');
    } catch (e) {
      XZLLLogger.e('❌ 撤回消息失败: $e');
    }
  }

  // ==================== 群聊消息发送 ====================

  /// 发送群聊文本消息
  ///
  /// [targetGroupId] 目标群组ID
  /// [content] 消息内容
  /// [replyInfo] 引用回复信息（可选）
  /// [callback] 发送回调
  Future<void> sendGroupTextMessage(
    String targetGroupId,
    String content, {
    ReplyInfo? replyInfo,
    XZLLMessageSendCallback? callback,
  }) async {
    try {
      final clientMsgId = UuidGenerator.generateClientMsgId();
      final chatId = ChatIdUtils.generateGroupChatId(targetGroupId);
      final timestamp = DateTime.now();

      final sendReq = GroupSendReq(
        msgId: Int64.ZERO,
        from: ProtoConverterUtil.snowflakeStringToInt64(_currentUserId),
        groupId: ProtoConverterUtil.snowflakeStringToInt64(targetGroupId),
        format: 1, // 文本消息
        content: content,
        time: Int64(timestamp.millisecondsSinceEpoch),
        replyInfo: replyInfo,
      );

      final protoRequest = ImProtoRequest(
        type: MsgType.GROUP_SEND,
        payload: sendReq.writeToBuffer(),
      );

      final bytes = protoRequest.writeToBuffer();

      final message = XZLLIMMessage(
        clientMsgId: clientMsgId,
        msgId: '',
        fromUserId: _currentUserId,
        toUserId: targetGroupId,
        content: content,
        type: 1,
        timestamp: timestamp,
        status: XZLLMessageStatus.sending,
        chatId: chatId,
        groupId: targetGroupId,
        replyToMsgId: replyInfo != null ? ProtoConverterUtil.int64ToSnowflakeString(replyInfo.replyToMsgId) : null,
        replyToContent: replyInfo?.replyToContent,
        replyToUserId: replyInfo != null ? ProtoConverterUtil.int64ToSnowflakeString(replyInfo.replyToUserId) : null,
        replyToNickname: replyInfo?.replyToNickname,
      );

      try {
        await _databaseManager.insertOrUpdateMessage(message);
        await _databaseManager.insertOrUpdateConversation(
          userId: _currentUserId,
          targetUserId: targetGroupId,
          chatId: chatId,
          lastMessage: content,
          lastMsgId: clientMsgId,
          lastMsgTime: timestamp.millisecondsSinceEpoch ~/ 1000,
          lastMsgFormat: 1,
          unreadCount: 0,
          chatType: ChatIdUtils.chatTypeGroup,
          groupId: targetGroupId,
        );

        XZLLLogger.d('✅ 群聊消息已保存到本地数据库');

        // Fix 6: 未连接时入队等待
        if (!isConnected) {
          _enqueuePendingSend(clientMsgId, chatId);
          XZLLLogger.i('📤 群聊消息已入队等待连接恢复: $clientMsgId');
          callback?.call(true, clientMsgId: clientMsgId, content: content);
          return;
        }

        if (_trySendBytesOrEnqueue(bytes, clientMsgId, chatId)) {
          XZLLLogger.i('📤 群聊消息已发送: clientMsgId=$clientMsgId, groupId=$targetGroupId');
        }

        callback?.call(true, clientMsgId: clientMsgId, content: content);
      } on StateError catch (e) {
        XZLLLogger.e('❌ 数据库未初始化，无法保存群聊消息: $e');
        callback?.call(false, errorMsg: '数据库未初始化: $e');
      } catch (e) {
        XZLLLogger.e('❌ 保存群聊消息到数据库失败: $e');
        await _markMessageFailed(clientMsgId, chatId);
        callback?.call(false, errorMsg: '本地保存失败: $e');
      }
    } catch (e) {
      XZLLLogger.e('❌ 发送群聊消息失败: $e');
      callback?.call(false, errorMsg: e.toString());
    }
  }

  /// 内部通用：构建并发送群聊媒体类 WebSocket 消息，并保存到本地数据库
  ///
  /// [targetGroupId] 目标群组ID  [format] MsgFormatEnum code  [contentJson] 消息内容JSON字符串
  Future<void> _sendGroupMediaMessage(
    String targetGroupId,
    int format,
    String contentJson, {
    XZLLMessageSendCallback? callback,
  }) async {
    try {
      final clientMsgId = UuidGenerator.generateClientMsgId();
      final chatId = ChatIdUtils.generateGroupChatId(targetGroupId);
      final timestamp = DateTime.now();

      final sendReq = GroupSendReq(
        msgId: Int64.ZERO,
        from: ProtoConverterUtil.snowflakeStringToInt64(_currentUserId),
        groupId: ProtoConverterUtil.snowflakeStringToInt64(targetGroupId),
        format: format,
        content: contentJson,
        time: Int64(timestamp.millisecondsSinceEpoch),
      );
      final protoRequest = ImProtoRequest(
        type: MsgType.GROUP_SEND,
        payload: sendReq.writeToBuffer(),
      );

      final preview = XZLLMessageType.contentPreview(format, contentJson);
      final message = XZLLIMMessage(
        clientMsgId: clientMsgId,
        msgId: '',
        fromUserId: _currentUserId,
        toUserId: targetGroupId,
        content: contentJson,
        type: format,
        timestamp: timestamp,
        status: XZLLMessageStatus.sending,
        chatId: chatId,
        groupId: targetGroupId,
      );
      try {
        await _databaseManager.insertOrUpdateMessage(message);
        await _databaseManager.insertOrUpdateConversation(
          userId: _currentUserId,
          targetUserId: targetGroupId,
          chatId: chatId,
          lastMessage: preview,
          lastMsgId: clientMsgId,
          lastMsgTime: timestamp.millisecondsSinceEpoch ~/ 1000,
          lastMsgFormat: format,
          unreadCount: 0,
          chatType: ChatIdUtils.chatTypeGroup,
          groupId: targetGroupId,
        );
        XZLLLogger.d('✅ 群聊媒体消息已保存到本地数据库');

        // Fix 6: 未连接时入队等待
        if (!isConnected) {
          _enqueuePendingSend(clientMsgId, chatId);
          XZLLLogger.i('📤 群聊媒体消息已入队等待连接恢复: $clientMsgId');
          callback?.call(true, clientMsgId: clientMsgId, content: contentJson);
          return;
        }

        if (_trySendBytesOrEnqueue(protoRequest.writeToBuffer(), clientMsgId, chatId)) {
          XZLLLogger.i('📤 群聊媒体消息已发送: format=$format, clientMsgId=$clientMsgId, groupId=$targetGroupId');
        }

        callback?.call(true, clientMsgId: clientMsgId, content: contentJson);
      } on StateError catch (e) {
        XZLLLogger.e('❌ 数据库未初始化，无法保存群聊媒体消息: $e');
        callback?.call(false, errorMsg: '数据库未初始化: $e');
      } catch (e) {
        XZLLLogger.e('❌ 保存群聊媒体消息到数据库失败: $e');
        await _markMessageFailed(clientMsgId, chatId);
        callback?.call(false, errorMsg: '本地保存失败: $e');
      }
    } catch (e) {
      XZLLLogger.e('❌ 发送群聊媒体消息失败: $e');
      callback?.call(false, errorMsg: e.toString());
    }
  }

  /// 发送群聊媒体消息（图片/语音/视频/文件）
  ///
  /// [targetGroupId] 目标群组ID
  /// [filePath] 本地文件路径
  /// [type] 消息类型 (image/voice/video/file)
  /// [duration] 语音/视频时长（秒），仅voice/video有效
  /// [callback] 发送回调
  Future<void> sendGroupMediaMessage(
    String targetGroupId,
    String filePath,
    XZLLMessageType type, {
    int duration = 0,
    String? thumbnailPath,
    XZLLMessageSendCallback? callback,
  }) async {
    final result = await uploadMedia(filePath, type, duration: duration);
    if (result == null) {
      callback?.call(false, errorMsg: '媒体文件上传失败');
      return;
    }
    final contentJson = type == XZLLMessageType.video
        ? await _buildVideoContentJson(result, thumbnailPath)
        : _enrichContentWithThumbnail(result);
    await _sendGroupMediaMessage(
      targetGroupId,
      result['msgFormat'] as int,
      contentJson,
      callback: callback,
    );
  }

  /// 发送群聊送达ACK（status=3，收到推送时自动调用）
  ///
  /// P1-4: 收到群推送时默认只发送达确认，只有SDK用户主动调用sendGroupReadAck时才发已读(status=4)
  void _sendGroupAckDelivery(String chatId, String msgId) {
    if (!isConnected) {
      XZLLLogger.w('未连接到服务器，无法发送群聊送达ACK');
      return;
    }

    try {
      // 从chatId中提取groupId
      final parts = chatId.split('-');
      String groupId = '';
      if (parts.length >= 3) {
        groupId = parts[2];
      }

      final ackReq = GroupAckReq(
        msgId: ProtoConverterUtil.snowflakeStringToInt64(msgId),
        userId: ProtoConverterUtil.snowflakeStringToInt64(_currentUserId),
        groupId: ProtoConverterUtil.snowflakeStringToInt64(groupId),
        status: 3, // 送达（未读）
      );

      final protoRequest = ImProtoRequest(
        type: MsgType.GROUP_ACK,
        payload: ackReq.writeToBuffer(),
      );

      final bytes = protoRequest.writeToBuffer();
      _channel?.sink.add(bytes);

      XZLLLogger.i('✓ 群聊送达ACK已发送: msgId=$msgId, chatId=$chatId');
    } catch (e) {
      XZLLLogger.e('❌ 发送群聊送达ACK失败: $e');
    }
  }

  /// 发送群聊已读确认
  /// @Deprecated 已弃用。群聊已读由 READ_RECEIPT 水位线机制统一处理
  @Deprecated('Use sendReadReceipt with chatType=2 instead')
  void sendGroupReadAck(String chatId, String msgId) {
    XZLLLogger.w('sendGroupReadAck 已弃用，请使用 sendReadReceipt(chatType: 2)');
    // no-op: 已读由 READ_RECEIPT 水位线机制处理
  }

  /// 撤回群聊消息
  ///
  /// [chatId] 群聊会话ID
  /// [msgId] 消息ID
  ///
  /// 治本说明：socket 发包仍为 fire-and-forget（保持 void），但撤回成败不再被
  /// "吞掉"——失败经 [setGroupWithdrawResultListener] 回调上送 UI；成功经全员
  /// 广播 push（走 `_messageStatusListener` 的 withdraw 态）上送。UI 层据此实现
  /// 撤回状态机，不再发包即本地标撤回。
  void withdrawGroupMessage(String chatId, String msgId) {
    if (!isConnected) {
      XZLLLogger.w('未连接到服务器，无法撤回群聊消息');
      return;
    }

    // 防护：msgId 为空(服务端 msgId 尚未回填)时 snowflakeStringToInt64('') → 0，
    // 服务端按 msgId<=0 拒绝，重演历史陷阱，这里前置拦截不写 socket。
    if (msgId.isEmpty) {
      XZLLLogger.w('群聊撤回 msgId 为空(服务端 msgId 尚未回填)，取消撤回不写 socket');
      return;
    }

    try {
      // 从chatId中提取groupId
      final parts = chatId.split('-');
      String groupId = '';
      if (parts.length >= 3) {
        groupId = parts[2];
      }
      // 防护：groupId 为空 → snowflakeStringToInt64('') → 0 → GroupWithdrawReq.groupId=0
      // 照发(和 msgId<=0 同类陷阱)，前置拦截不写 socket。
      if (groupId.isEmpty) {
        XZLLLogger.w('群聊撤回 groupId 解析为空(chatId=$chatId)，取消撤回不写 socket');
        return;
      }

      // 登记挂起 msgId：服务端错误响应 payload 为空(不带 msgId)，靠它把失败关联回 UI。
      // UI 层单飞保证同一时刻至多一条在途，故单字段即可。
      _pendingGroupWithdrawMsgId = msgId;

      final withdrawReq = GroupWithdrawReq(
        msgId: ProtoConverterUtil.snowflakeStringToInt64(msgId),
        from: ProtoConverterUtil.snowflakeStringToInt64(_currentUserId),
        groupId: ProtoConverterUtil.snowflakeStringToInt64(groupId),
        withdrawTime: Int64(DateTime.now().millisecondsSinceEpoch),
      );

      final protoRequest = ImProtoRequest(
        type: MsgType.GROUP_WITHDRAW,
        payload: withdrawReq.writeToBuffer(),
      );

      final bytes = protoRequest.writeToBuffer();
      _channel?.sink.add(bytes);

      XZLLLogger.i('✓ 群聊消息撤回请求已发送: msgId=$msgId, chatId=$chatId');
    } catch (e) {
      XZLLLogger.e('❌ 撤回群聊消息失败: $e');
    }
  }

  /// 设置消息接收监听器
  void setMessageListener(XZLLMessageListener listener) {
    _messageListener = listener;
    XZLLLogger.i('消息监听器已设置');
  }

  /// 设置消息状态变化监听器
  void setMessageStatusListener(XZLLMessageStatusListener listener) {
    _messageStatusListener = listener;
    XZLLLogger.i('消息状态监听器已设置');
  }

  /// 设置消息撤回监听器
  void setMessageWithdrawnListener(XZLLMessageWithdrawnListener listener) {
    _messageWithdrawnListener = listener;
    XZLLLogger.i('消息撤回监听器已设置');
  }

  /// 设置群聊撤回结果监听器（仅请求方收到服务端拒绝时触发）
  /// 治假成功：服务端拒绝时经此回调上送 UI，UI 据此回滚"撤回中"态。
  void setGroupWithdrawResultListener(XZLLGroupWithdrawResultListener listener) {
    _groupWithdrawResultListener = listener;
    XZLLLogger.i('群聊撤回结果监听器已设置');
  }

  /// 设置已读回执监听器
  void setReadReceiptListener(XZLLReadReceiptListener listener) {
    _readReceiptListener = listener;
    XZLLLogger.i('已读回执监听器已设置');
  }

  /// 设置输入状态监听器
  void setTypingStatusListener(XZLLTypingStatusListener listener) {
    _typingStatusListener = listener;
    XZLLLogger.i('输入状态监听器已设置');
  }

  /// 设置好友请求推送监听器
  void setFriendRequestPushListener(XZLLFriendRequestPushListener listener) {
    _friendRequestPushListener = listener;
    XZLLLogger.i('好友请求推送监听器已设置');
  }

  /// 设置好友响应推送监听器
  void setFriendResponsePushListener(XZLLFriendResponsePushListener listener) {
    _friendResponsePushListener = listener;
    XZLLLogger.i('好友响应推送监听器已设置');
  }

  /// 设置好友在线状态推送监听器
  void setFriendPresenceListener(XZLLFriendPresenceListener listener) {
    _friendPresenceListener = listener;
    XZLLLogger.i('好友在线状态监听器已设置');
  }

  /// 设置通话信令监听器
  void setCallSignalingListener(XZLLCallSignalingListener listener) {
    _callSignalingListener = listener;
    XZLLLogger.i('通话信令监听器已设置');
  }

  /// 设置当前打开的会话ID（用于上下文感知ACK）
  ///
  /// 当用户打开聊天界面时调用此方法，SDK会自动根据会话打开状态发送已读/未读ACK
  ///
  /// [chatId] 会话ID，传入空字符串表示清空当前打开的会话
  void setCurrentOpenChatId(String chatId) {
    _currentOpenChatId = chatId;
    if (chatId.isEmpty) {
      XZLLLogger.i('🔒 清空当前打开会话（SDK层）');
    } else {
      XZLLLogger.i('📌 设置当前打开会话: $chatId');
    }
  }

  // ==================== 群@消息 ====================

  /// 发送群聊文本消息（带@提及）
  ///
  /// [groupId] 目标群组ID
  /// [content] 消息内容
  /// [mentionedUserIds] 被@的用户ID列表
  /// [callback] 发送回调
  Future<void> sendGroupTextMessageWithMention({
    required String groupId,
    required String content,
    required List<String> mentionedUserIds,
    ReplyInfo? replyInfo,
    XZLLMessageSendCallback? callback,
  }) async {
    if (!isConnected) {
      callback?.call(false, errorMsg: '未连接到服务器');
      return;
    }

    try {
      final clientMsgId = UuidGenerator.generateClientMsgId();
      final chatId = ChatIdUtils.generateGroupChatId(groupId);
      final timestamp = DateTime.now();

      // 判断是否@所有人
      final bool atAll = mentionedUserIds.contains('0') || mentionedUserIds.contains('all');
      // 过滤掉特殊标记，只保留实际用户ID
      final actualUserIds = mentionedUserIds.where((id) => id != '0' && id != 'all').toList();

      // 构建Protobuf消息，使用proto的atUserIds（field 11）和atAll（field 12）字段
      final sendReq = GroupSendReq(
        msgId: Int64.ZERO,
        from: ProtoConverterUtil.snowflakeStringToInt64(_currentUserId),
        groupId: ProtoConverterUtil.snowflakeStringToInt64(groupId),
        format: 1, // 文本消息
        content: content,
        time: Int64(timestamp.millisecondsSinceEpoch),
        atUserIds: ProtoConverterUtil.snowflakeStringsToInt64List(actualUserIds),
        atAll: atAll,
        replyInfo: replyInfo,
      );

      final protoRequest = ImProtoRequest(
        type: MsgType.GROUP_SEND,
        payload: sendReq.writeToBuffer(),
      );

      final bytes = protoRequest.writeToBuffer();

      // 先存DB再发WS
      // 群聊@消息直接设为serverReceived（方案A：群聊只显示送达，不等待ACK流转）
      final message = XZLLIMMessage(
        clientMsgId: clientMsgId,
        msgId: '',
        fromUserId: _currentUserId,
        toUserId: groupId,
        content: content,
        type: 1,
        timestamp: timestamp,
        status: XZLLMessageStatus.serverReceived,
        chatId: chatId,
        mentionedUserIds: mentionedUserIds,
        groupId: groupId,
        replyToMsgId: replyInfo != null
            ? ProtoConverterUtil.int64ToSnowflakeString(replyInfo.replyToMsgId)
            : null,
        replyToContent: replyInfo?.replyToContent,
        replyToUserId: replyInfo != null
            ? ProtoConverterUtil.int64ToSnowflakeString(replyInfo.replyToUserId)
            : null,
        replyToNickname: replyInfo?.replyToNickname,
      );

      try {
        await _databaseManager.insertOrUpdateMessage(message);
        await _databaseManager.insertOrUpdateConversation(
          userId: _currentUserId,
          targetUserId: groupId,
          chatId: chatId,
          lastMessage: content,
          lastMsgId: clientMsgId,
          lastMsgTime: timestamp.millisecondsSinceEpoch ~/ 1000,
          lastMsgFormat: 1,
          unreadCount: 0,
          chatType: ChatIdUtils.chatTypeGroup,
          groupId: groupId,
        );

        XZLLLogger.d('✅ 群@消息已保存到本地数据库');

        _channel?.sink.add(bytes);
        XZLLLogger.i('📤 群@消息已发送: clientMsgId=$clientMsgId, groupId=$groupId, mentionCount=${mentionedUserIds.length}');

        callback?.call(true, clientMsgId: clientMsgId);
      } on StateError catch (e) {
        XZLLLogger.e('❌ 数据库未初始化，无法保存群@消息: $e');
        callback?.call(false, errorMsg: '数据库未初始化: $e');
      } catch (e) {
        XZLLLogger.e('❌ 保存群@消息到数据库失败: $e');
        callback?.call(false, errorMsg: '本地保存失败: $e');
      }
    } catch (e) {
      XZLLLogger.e('❌ 发送群@消息失败: $e');
      callback?.call(false, errorMsg: e.toString());
    }
  }

  // ==================== 草稿管理 ====================

  /// 用户离开聊天界面时保存草稿
  ///
  /// [chatId] 会话ID
  /// [draftContent] 草稿内容（为空则删除草稿）
  Future<void> onUserLeaveChat(String chatId, String draftContent) async {
    try {
      if (draftContent.isNotEmpty) {
        await _databaseManager.saveDraft(chatId, draftContent);
        XZLLLogger.i('📝 离开会话，草稿已保存: chatId=$chatId');
      } else {
        await _databaseManager.deleteDraft(chatId);
        XZLLLogger.i('🗑️ 离开会话，草稿为空，已删除: chatId=$chatId');
      }
    } catch (e) {
      XZLLLogger.e('❌ 保存草稿失败: $e');
    }
  }

  /// 用户进入聊天界面时加载草稿
  ///
  /// [chatId] 会话ID
  /// 返回草稿内容
  Future<String> onUserEnterChat(String chatId) async {
    try {
      final draft = await _databaseManager.getDraft(chatId);
      if (draft.isNotEmpty) {
        XZLLLogger.i('📝 进入会话，加载草稿: chatId=$chatId, length=${draft.length}');
      }
      return draft;
    } catch (e) {
      XZLLLogger.e('❌ 加载草稿失败: $e');
      return '';
    }
  }

  /// 获取指定会话的草稿
  Future<String> getDraft(String chatId) async {
    return await _databaseManager.getDraft(chatId);
  }

  /// 获取所有草稿
  Future<Map<String, String>> getAllDrafts() async {
    return await _databaseManager.getAllDrafts();
  }

  // ==================== 免打扰 & 置顶 ====================

  /// 设置会话免打扰
  ///
  /// 同时更新本地DB和服务端
  /// [chatId] 会话ID
  /// [muted] 是否免打扰
  Future<void> muteConversation(String chatId, bool muted) async {
    try {
      // 1. 更新本地DB
      await _databaseManager.setConversationMuted(chatId, _currentUserId, muted);
      XZLLLogger.i('🔔 免打扰设置已保存到本地: chatId=$chatId, muted=$muted');

      // 2. 同步到服务端
      if (_config != null) {
        final httpClient = XZLLIMClient.debugHttpClient ?? http.Client();
        try {
          final url = '${_config!.baseUrl}/im-business/api/conversation/settings/mute';
          final response = await httpClient.put(
            Uri.parse(url),
            headers: {
              'Authorization': 'Bearer $_token',
              'token': _token,
              'uid': _currentUserId,
              'Content-Type': 'application/json',
            },
            body: json.encode({
              'chatId': chatId,
              'muted': muted,
            }),
          );
          if (response.statusCode == 200) {
            final jsonData = json.decode(response.body);
            if (jsonData['code'] == 200) {
              XZLLLogger.i('✅ 免打扰设置已同步到服务端');
            } else {
              XZLLLogger.w('⚠️ 服务端免打扰设置失败: ${jsonData['msg']}');
            }
          } else {
            XZLLLogger.w('⚠️ 服务端免打扰设置失败: HTTP ${response.statusCode}');
          }
        } catch (e) {
          XZLLLogger.w('⚠️ 同步免打扰设置到服务端失败: $e（本地已生效）');
        } finally {
          if (XZLLIMClient.debugHttpClient == null) {
            httpClient.close();
          }
        }
      }
    } catch (e) {
      XZLLLogger.e('❌ 设置免打扰失败: $e');
    }
  }

  /// 设置会话置顶
  ///
  /// 同时更新本地DB和服务端
  /// [chatId] 会话ID
  /// [pinned] 是否置顶
  Future<void> pinConversation(String chatId, bool pinned) async {
    try {
      // 1. 更新本地DB
      await _databaseManager.setConversationPinned(chatId, _currentUserId, pinned);
      XZLLLogger.i('📌 置顶设置已保存到本地: chatId=$chatId, pinned=$pinned');

      // 2. 同步到服务端
      if (_config != null) {
        final httpClient = XZLLIMClient.debugHttpClient ?? http.Client();
        try {
          final url = '${_config!.baseUrl}/im-business/api/conversation/settings/pin';
          final response = await httpClient.put(
            Uri.parse(url),
            headers: {
              'Authorization': 'Bearer $_token',
              'token': _token,
              'uid': _currentUserId,
              'Content-Type': 'application/json',
            },
            body: json.encode({
              'chatId': chatId,
              'pinned': pinned,
            }),
          );
          if (response.statusCode == 200) {
            final jsonData = json.decode(response.body);
            if (jsonData['code'] == 200) {
              XZLLLogger.i('✅ 置顶设置已同步到服务端');
            } else {
              XZLLLogger.w('⚠️ 服务端置顶设置失败: ${jsonData['msg']}');
            }
          } else {
            XZLLLogger.w('⚠️ 服务端置顶设置失败: HTTP ${response.statusCode}');
          }
        } catch (e) {
          XZLLLogger.w('⚠️ 同步置顶设置到服务端失败: $e（本地已生效）');
        } finally {
          if (XZLLIMClient.debugHttpClient == null) {
            httpClient.close();
          }
        }
      }
    } catch (e) {
      XZLLLogger.e('❌ 设置置顶失败: $e');
    }
  }

  /// 查询会话是否免打扰
  Future<bool> isConversationMuted(String chatId) async {
    return await _databaseManager.isConversationMuted(chatId, _currentUserId);
  }

  /// 获取所有置顶的会话ID
  Future<List<String>> getPinnedChatIds() async {
    return await _databaseManager.getPinnedChatIds(_currentUserId);
  }

  /// 获取所有会话设置
  Future<Map<String, Map<String, dynamic>>> getAllConversationSettings() async {
    return await _databaseManager.getAllConversationSettings(_currentUserId);
  }

  /// 处理接收到的消息
  void _onMessage(dynamic message) {
    try {
      if (message is! Uint8List && message is! List<int>) {
        XZLLLogger.w('收到非二进制消息，跳过');
        return;
      }

      final bytes = message is Uint8List ? message : Uint8List.fromList(message);
      final protoResponse = ImProtoResponse.fromBuffer(bytes);

      XZLLLogger.i('📨 收到消息: type=${protoResponse.type.name}, code=${protoResponse.code}');

      switch (protoResponse.type) {
        case MsgType.C2C_SEND:
          _handleAckMessage(protoResponse);
          break;
        case MsgType.C2C_MSG_PUSH:
          _handlePushMsg(protoResponse);
          break;
        case MsgType.C2C_ACK:
          _handleAckMessage(protoResponse);
          break;
        case MsgType.C2C_WITHDRAW:
          _handleWithdrawMessage(protoResponse);
          break;
        case MsgType.GROUP_SEND:
          _handleGroupSendAck(protoResponse);
          break;
        case MsgType.GROUP_MSG_PUSH:
          _handleGroupPushMsg(protoResponse);
          break;
        case MsgType.GROUP_ACK:
          _handleGroupAckMessage(protoResponse);
          break;
        case MsgType.GROUP_WITHDRAW:
          _handleGroupWithdrawMessage(protoResponse);
          break;
        case MsgType.FRIEND_REQUEST:
          _handleFriendRequest(protoResponse);
          break;
        case MsgType.FRIEND_RESPONSE:
          _handleFriendResponse(protoResponse);
          break;
        case MsgType.READ_RECEIPT_PUSH:
          _handleReadReceiptPush(protoResponse);
          break;
        case MsgType.TYPING_STATUS_PUSH:
          _handleTypingStatusPush(protoResponse);
          break;
        case MsgType.PRESENCE_PUSH:
          _handleFriendPresencePush(protoResponse);
          break;
        case MsgType.CALL_PUSH:
        case MsgType.CALL_ANSWER:
        case MsgType.CALL_REJECT:
        case MsgType.CALL_END:
          _handleCallSignaling(protoResponse);
          break;
        default:
          XZLLLogger.i('未处理的消息类型: ${protoResponse.type.name}');
          break;
      }
    } catch (e) {
      XZLLLogger.e('❌ 处理消息失败: $e');
    }
  }

  /// 处理已读回执推送
  void _handleReadReceiptPush(ImProtoResponse protoResponse) {
    try {
      final push = ReadReceiptPush.fromBuffer(protoResponse.payload);

      final fromUserId = ProtoConverterUtil.int64ToSnowflakeString(push.fromUserId);
      final toUserId = ProtoConverterUtil.int64ToSnowflakeString(push.toUserId);
      final lastReadMsgId = ProtoConverterUtil.int64ToSnowflakeString(push.lastReadMsgId);
      final chatType = push.chatType;

      // 重建 chatId：proto 的 chatId 字段是 fixed64，无法承载复合字符串，需从 userId 重建
      String chatId;
      if (chatType == 2) {
        // 群聊格式: 100-2-groupId，toUserId 就是 groupId
        chatId = '100-2-$toUserId';
      } else {
        // C2C 格式: 100-1-smallId-bigId
        final id1 = int.parse(fromUserId);
        final id2 = int.parse(toUserId);
        final smallId = id1 < id2 ? fromUserId : toUserId;
        final bigId = id1 < id2 ? toUserId : fromUserId;
        chatId = '100-1-$smallId-$bigId';
      }

      XZLLLogger.i('📬 收到已读回执推送: chatId=$chatId, fromUserId=$fromUserId, lastReadMsgId=$lastReadMsgId, chatType=$chatType');

      // 调用已读回执监听器
      if (_readReceiptListener != null) {
        _readReceiptListener!(chatId, fromUserId, lastReadMsgId, chatType);
      } else {
        XZLLLogger.w('⚠️ 已读回执监听器未设置，跳过处理');
      }

      // 更新本地数据库中消息的已读状态
      _updateMessageReadStatus(chatId, lastReadMsgId);
    } catch (e) {
      XZLLLogger.e('❌ 处理已读回执推送失败: $e');
    }
  }

  /// 处理通话信令（CALL_PUSH/CALL_ANSWER/CALL_REJECT/CALL_END）
  void _handleCallSignaling(ImProtoResponse protoResponse) {
    try {
      final type = protoResponse.type;
      XZLLLogger.i('📞 收到通话信令: type=${type.name}');

      if (_callSignalingListener != null) {
        _callSignalingListener!(type, Uint8List.fromList(protoResponse.payload));
      } else {
        XZLLLogger.w('⚠️ 通话信令监听器未设置，跳过处理');
      }
    } catch (e) {
      XZLLLogger.e('❌ 处理通话信令失败: $e');
    }
  }

  /// 处理输入状态推送
  void _handleTypingStatusPush(ImProtoResponse protoResponse) {
    try {
      final push = TypingStatusPush.fromBuffer(protoResponse.payload);

      final fromUserId = ProtoConverterUtil.int64ToSnowflakeString(push.fromUserId);
      final typingType = push.chatType;

      XZLLLogger.i('⌨️ 收到输入状态推送: from=$fromUserId, typingType=$typingType');

      if (_typingStatusListener != null) {
        final type = typingType == 2
            ? XZLLTypingType.recording
            : XZLLTypingType.typing;
        _typingStatusListener!(fromUserId, type);
      }
    } catch (e) {
      XZLLLogger.e('❌ 处理输入状态推送失败: $e');
    }
  }

  /// 更新本地数据库中消息的已读状态
  void _updateMessageReadStatus(String chatId, String lastReadMsgId) async {
    try {
      final lastMsgIdInt = int.tryParse(lastReadMsgId);
      if (lastMsgIdInt == null || lastMsgIdInt <= 0) {
        XZLLLogger.w('lastReadMsgId无效，跳过数据库更新: $lastReadMsgId');
        return;
      }
      // 批量更新该会话中 lastReadMsgId 之前的所有消息为已读
      await _databaseManager.updateMessageReadStatus(chatId, lastReadMsgId);
      XZLLLogger.i('✓ 已更新本地消息已读状态: chatId=$chatId, lastReadMsgId=$lastReadMsgId');
    } catch (e) {
      XZLLLogger.e('❌ 更新本地消息已读状态失败: $e');
    }
  }

  /// 处理推送消息
  void _handlePushMsg(ImProtoResponse protoResponse) async {
    try {
      final pushMsg = C2CMsgPush.fromBuffer(protoResponse.payload);

      final clientMsgId = ProtoConverterUtil.bytesToUuidString(pushMsg.clientMsgId);
      final msgId = ProtoConverterUtil.int64ToSnowflakeString(pushMsg.msgId);
      final from = ProtoConverterUtil.int64ToSnowflakeString(pushMsg.from);
      final to = ProtoConverterUtil.int64ToSnowflakeString(pushMsg.to);
      final chatId = ChatIdUtils.generateC2CChatId(from, to);

      // ✅ 短期内存去重：最终以本地DB merge 为准
      if (_isDuplicateMessage(msgId: msgId, clientMsgId: clientMsgId)) {
        XZLLLogger.w('⚠️ 重复消息，已忽略 - msgId: $msgId, clientMsgId: $clientMsgId');
        return;
      }

      final message = XZLLIMMessage(
        clientMsgId: clientMsgId,
        msgId: msgId,
        fromUserId: from,
        toUserId: to,
        content: pushMsg.content,
        type: pushMsg.format,
        timestamp: DateTime.fromMillisecondsSinceEpoch(pushMsg.time.toInt()),
        status: XZLLMessageStatus.unRead,
        chatId: chatId,
        replyToMsgId: pushMsg.hasReplyInfo() ? ProtoConverterUtil.int64ToSnowflakeString(pushMsg.replyInfo.replyToMsgId) : null,
        replyToContent: pushMsg.hasReplyInfo() ? pushMsg.replyInfo.replyToContent : null,
        replyToUserId: pushMsg.hasReplyInfo() ? ProtoConverterUtil.int64ToSnowflakeString(pushMsg.replyInfo.replyToUserId) : null,
        replyToNickname: pushMsg.hasReplyInfo() ? pushMsg.replyInfo.replyToNickname : null,
      );

      XZLLLogger.i('📬 收到新消息（已去重）: $message');

      // 保存消息到数据库，成功后再写短期去重缓存，避免DB失败时误挡后续重推
      bool isNewMessage = false;
      try {
        isNewMessage = await _databaseManager.insertOrUpdateMessage(message);
      } catch (e) {
        XZLLLogger.e('[SDK] ❌ 保存收到的C2C消息到DB失败（仍会通知UI）: $e');
      }
      _addToMessageCache(msgId: msgId, clientMsgId: clientMsgId);

      // 更新会话（收到新消息，未读数需要累加）
      await _databaseManager.insertOrUpdateConversation(
        userId: _currentUserId,
        targetUserId: from,
        chatId: chatId,
        lastMessage: XZLLMessageType.contentPreview(pushMsg.format, pushMsg.content),
        lastMsgId: msgId,
        lastMsgTime: pushMsg.time.toInt() ~/ 1000, // 毫秒转秒
        lastMsgFormat: pushMsg.format,
        incrementUnread: true,
      );

      // 只有新消息才通知 UI，DB 合并的重复消息不重复回调
      if (isNewMessage) {
        _messageListener?.call(message);
      }

      // 异步预下载媒体文件（缩略图/语音）
      _mediaDownloadManager.enqueueForMessage(message);

      // ✅ 上下文感知ACK：根据会话打开状态自动发送ACK
      _sendSmartAck(clientMsgId, msgId, from, to, chatId);
    } catch (e) {
      XZLLLogger.e('❌ 解析推送消息失败: $e');
    }
  }

  /// 处理ACK消息
  void _handleAckMessage(ImProtoResponse protoResponse) async {
    try {
      final ack = C2CAckReq.fromBuffer(protoResponse.payload);

      final clientMsgId = ProtoConverterUtil.bytesToUuidString(ack.clientMsgId);
      final msgId = ProtoConverterUtil.int64ToSnowflakeString(ack.msgId);
      final status = ack.status;

      XZLLLogger.i('✓ 收到ACK: clientMsgId=$clientMsgId, status=$status');

      // 更新数据库中的消息状态
      await _databaseManager.updateMessageStatus(clientMsgId, status, msgId: msgId);

      _messageStatusListener?.call(clientMsgId, status, msgId);
    } catch (e) {
      XZLLLogger.e('❌ 解析ACK消息失败: $e');
    }
  }

  /// 处理群聊发送ACK（GROUP_SEND的响应）
  ///
  /// 处理群聊发送ACK
  /// 服务端当前返回空payload（没有msgId），无法将 clientMsgId 与 serverMsgId 关联。
  /// 仅记录 ACK 状态。后续服务端如返回 msgId，可在此处补回本地 DB。
  void _handleGroupSendAck(ImProtoResponse protoResponse) async {
    try {
      final code = protoResponse.code;
      XZLLLogger.d('📤 收到群聊发送ACK: code=$code');

      if (code == 1) {
        // 群聊 ACK 确认发送成功：将所有 sending 状态的群消息更新为 serverReceived
        final sendingMessages = await _databaseManager.getSendingMessages();
        for (final msg in sendingMessages) {
          if (ChatIdUtils.isGroupChat(msg.chatId ?? '')) {
            await _databaseManager.updateMessageStatus(
              msg.clientMsgId ?? '',
              XZLLMessageStatus.serverReceived.code,
            );
            _messageStatusListener?.call(msg.clientMsgId ?? '', XZLLMessageStatus.serverReceived.code, msg.msgId);
            XZLLLogger.i('📤 群消息状态更新为 serverReceived: clientMsgId=${msg.clientMsgId}');
          }
        }
      } else {
        // 发送失败（如用户已退出群聊、群已解散、被禁言(code=-5)等），标记为 sendFailed
        // feat-group-permissions：透传服务端业务 code（如 -5=MUTED）到回调第 4 参，
        // 客户端可据此区分"被禁言 fail"与普通 fail。status 仍翻译为 sendFailed(-1)。
        XZLLLogger.w('📤 群聊发送失败: code=$code');
        final sendingMessages = await _databaseManager.getSendingMessages();
        for (final msg in sendingMessages) {
          if (ChatIdUtils.isGroupChat(msg.chatId ?? '')) {
            await _markMessageFailed(msg.clientMsgId ?? '', msg.chatId ?? '', bizCode: code);
            XZLLLogger.w('📤 群消息标记为发送失败: clientMsgId=${msg.clientMsgId}, bizCode=$code');
          }
        }
      }
    } catch (e) {
      XZLLLogger.e('❌ 处理群聊发送ACK异常: $e');
    }
  }

  /// 处理撤回消息
  void _handleWithdrawMessage(ImProtoResponse protoResponse) async {
    try {
      final withdraw = C2CWithdrawReq.fromBuffer(protoResponse.payload);

      final msgId = ProtoConverterUtil.int64ToSnowflakeString(withdraw.msgId);
      final from = ProtoConverterUtil.int64ToSnowflakeString(withdraw.from);
      final to = ProtoConverterUtil.int64ToSnowflakeString(withdraw.to);
      final chatId = ChatIdUtils.generateC2CChatId(from, to);

      XZLLLogger.i('🗑️ 收到撤回通知: msgId=$msgId, chatId=$chatId');

      // 判断是对方撤回还是自己撤回
      if (from == _currentUserId) {
        // 自己撤回的消息
        await _databaseManager.withdrawMyMessage(chatId, msgId);
      } else {
        // 对方撤回的消息
        await _databaseManager.withdrawMessage(chatId, msgId);
      }

      // 通知UI层
      _messageStatusListener?.call(msgId, XZLLMessageStatus.withdraw.code, msgId);
      _messageWithdrawnListener?.call(chatId, msgId);
    } catch (e) {
      XZLLLogger.e('❌ 解析撤回消息失败: $e');
    }
  }

  /// 处理群聊推送消息
  void _handleGroupPushMsg(ImProtoResponse protoResponse) async {
    try {
      final pushMsg = GroupMsgPush.fromBuffer(protoResponse.payload);

      final msgId = ProtoConverterUtil.int64ToSnowflakeString(pushMsg.msgId);
      final from = ProtoConverterUtil.int64ToSnowflakeString(pushMsg.from);
      final groupId = ProtoConverterUtil.int64ToSnowflakeString(pushMsg.groupId);
      final groupName = pushMsg.groupName;
      final chatId = ChatIdUtils.generateGroupChatId(groupId);

      // 内存去重：快速判断是否重复，但不再直接 return
      // 因为自己的群消息推送可能携带本地缺失的 msgId，需要走 DB merge 回填
      final isMemoryDuplicate = _isDuplicateMessage(msgId: msgId);
      if (isMemoryDuplicate) {
        XZLLLogger.d('⚠️ 内存缓存命中群消息，仍执行DB merge: msgId=$msgId');
      }

      // 解析群@消息：使用proto的atUserIds（field 16）和atAll（field 17）字段
      List<String>? mentionedUserIds;
      if (pushMsg.atUserIds.isNotEmpty) {
        mentionedUserIds = ProtoConverterUtil.int64ListToSnowflakeStrings(pushMsg.atUserIds);
        if (mentionedUserIds.contains(_currentUserId)) {
          XZLLLogger.i('📢 你在群聊中被@了: groupId=$groupId');
        }
      }
      if (pushMsg.atAll) {
        XZLLLogger.i('📢 @所有人: groupId=$groupId');
        // CH7W-069：atAll 折入 mentionedUserIds（特殊值 'all'），客户端
        // push 链统一按列表判断，与 SDK DB 置位口径一致
        mentionedUserIds = [...?mentionedUserIds, 'all'];
      }

      // 走查反馈：群气泡发送者名优先读消息自带昵称，proto push 无昵称字段
      // 导致实时入库 from_nickname 恒空 → 成员表未就绪时气泡显示截断 ID
      //（「一会中文一会 ID」）。入库前从本地成员缓存补昵称。
      final pusherNickname = await _cachedMemberNickname(groupId, from);

      final message = XZLLIMMessage(
        clientMsgId: '',
        msgId: msgId,
        fromUserId: from,
        toUserId: groupId,
        content: pushMsg.content,
        type: pushMsg.format,
        timestamp: DateTime.fromMillisecondsSinceEpoch(pushMsg.time.toInt()),
        status: XZLLMessageStatus.unRead,
        chatId: chatId,
        mentionedUserIds: mentionedUserIds,
        groupId: groupId,
        fromNickname: pusherNickname,
        replyToMsgId: pushMsg.hasReplyInfo() ? ProtoConverterUtil.int64ToSnowflakeString(pushMsg.replyInfo.replyToMsgId) : null,
        replyToContent: pushMsg.hasReplyInfo() ? pushMsg.replyInfo.replyToContent : null,
        replyToUserId: pushMsg.hasReplyInfo() ? ProtoConverterUtil.int64ToSnowflakeString(pushMsg.replyInfo.replyToUserId) : null,
        replyToNickname: pushMsg.hasReplyInfo() ? pushMsg.replyInfo.replyToNickname : null,
      );

      XZLLLogger.i('📬 收到群聊消息: groupId=$groupId, from=$from, msgId=$msgId');

      // 始终走 DB merge（确保 msgId 回填到自己发的消息记录）
      bool isNewMessage = false;
      try {
        isNewMessage = await _databaseManager.insertOrUpdateMessage(message);
      } catch (e) {
        XZLLLogger.e('[SDK] ❌ 保存收到的群聊消息到DB失败（仍会通知UI）: $e');
      }
      _addToMessageCache(msgId: msgId);

      // 只有真正新消息才更新会话和通知 UI
      if (isNewMessage) {
        await _databaseManager.insertOrUpdateConversation(
          userId: _currentUserId,
          targetUserId: groupId,
          chatId: chatId,
          lastMessage: XZLLMessageType.contentPreview(pushMsg.format, pushMsg.content),
          lastMsgId: msgId,
          lastMsgTime: pushMsg.time.toInt() ~/ 1000,
          lastMsgFormat: pushMsg.format,
          incrementUnread: true,
          chatType: ChatIdUtils.chatTypeGroup,
          groupId: groupId,
          groupName: groupName,
          // CH7W-069 有人@我：被@（proto field 16）或@所有人（field 17）时置位，
          // 会话列表显示 [有人@我]；已读（updateConversationUnreadCount）清零。
          // 普通消息传 null 不动原值（false=清除语义，不能每条消息都清）
          atMeFlag:
              pushMsg.atAll || (mentionedUserIds?.contains(_currentUserId) ?? false)
                  ? true
                  : null,
        );

        _messageListener?.call(message);
        _mediaDownloadManager.enqueueForMessage(message);
      } else {
        XZLLLogger.d('📋 群消息DB merge完成（可能是自己发送的消息回填msgId）');
        // 自己发送的群消息：DB 已通过模糊匹配回填服务端 msgId，
        // 但 UI 内存列表仍是空串，回调一次让本地 msgId 同步——
        // 否则撤回时 snowflakeStringToInt64('') → 0，服务端静默丢弃
        if (from == _currentUserId && msgId.isNotEmpty) {
          final local = await _databaseManager.getMessageByMsgId(msgId, chatId);
          final clientMsgId = local?.clientMsgId ?? '';
          if (clientMsgId.isNotEmpty) {
            _messageStatusListener?.call(
              clientMsgId,
              XZLLMessageStatus.serverReceived.code,
              msgId,
            );
            XZLLLogger.i('📋 自己的群消息 msgId 已回填并通知UI: clientMsgId=$clientMsgId, msgId=$msgId');
          }
        }
      }

      // 收到群推送发送达ACK(status=3)
      _sendGroupAckDelivery(chatId, msgId);
    } catch (e) {
      XZLLLogger.e('❌ 解析群聊推送消息失败: $e');
    }
  }

  /// 处理群聊ACK消息（群成员已读回执）
  ///
  /// 方案A：群聊只显示送达状态（单勾），不显示已读双勾。
  /// 此方法保留用于记录已读统计，但不触发UI状态更新。
  void _handleGroupAckMessage(ImProtoResponse protoResponse) async {
    try {
      final ack = GroupAckReq.fromBuffer(protoResponse.payload);

      final msgId = ProtoConverterUtil.int64ToSnowflakeString(ack.msgId);
      final status = ack.status;

      // 只记录日志，不更新UI状态（方案A：群聊不显示已读双勾）
      XZLLLogger.d('📊 收到群聊已读ACK（仅记录，不更新UI）: msgId=$msgId, status=$status');

      // 可选：更新数据库用于后台统计，但不触发UI更新
      // if (msgId.isNotEmpty) {
      //   await _databaseManager.updateMessageStatus(msgId, status);
      // }
      // 不调用 _messageStatusListener，避免UI显示已读双勾
    } catch (e) {
      XZLLLogger.e('❌ 解析群聊ACK消息失败: $e');
    }
  }

  /// 处理群聊撤回消息
  ///
  /// GROUP_WITHDRAW 一型两用，靠 ImProtoResponse.code 区分语义（治假成功核心）：
  ///  - code == 服务端成功码(1，兼容旧 ack 0) + payload 可解出有效
  ///    GroupWithdrawPush(msgId!=0)：全员广播(含请求方自己)，走 DB 撤回 + UI 通知；
  ///    from==self 即请求方的成功确认；
  ///  - code == 成功码 + payload 空(push.msgId==0)：请求方收到的成功 ack，仅记日志；
  ///  - code 为错误码(-1/-2 等)：请求方收到的错误响应，回调 UI 撤回失败，return。
  /// 历史问题1：旧实现不读 code，直接当广播解析 → 失败响应被解析成 msgId=0 的
  /// 空对象后 catch 吞掉，"客户端没听见"，故假成功。
  /// 历史问题2：一度用 code!=0 判失败，但服务端 ProtoResponseCode.SUCCESS=1，
  /// 成功广播/ack 都被误判成"服务端拒绝"（假失败）。
  void _handleGroupWithdrawMessage(ImProtoResponse protoResponse) async {
    final code = protoResponse.code;

    // 服务端 ProtoResponseCode：SUCCESS=1、PARAM_ERROR=-1、SYSTEM_ERROR=-2。
    // 兼容历史 ack code=0（视为成功）。
    final isSuccessCode = code == 1 || code == 0;

    // 分支1：失败响应（-1/-2 等错误码）。payload 为空、解析不出有效 msgId，
    // 绝不能当广播处理（否则空对象会被当成"撤回 msgId=0 的消息"误撤回）。
    // 靠挂起 msgId 关联回 UI。
    if (!isSuccessCode) {
      final pending = _pendingGroupWithdrawMsgId ?? '';
      _pendingGroupWithdrawMsgId = null;
      XZLLLogger.w('🗑️ 群聊撤回被服务端拒绝: code=$code, pendingMsgId=$pending');
      _groupWithdrawResultListener?.call(pending, false, '服务端拒绝撤回(code=$code)');
      return;
    }

    try {
      final withdraw = GroupWithdrawPush.fromBuffer(protoResponse.payload);

      // 分支2：成功 ack。payload 空 → push.msgId=0，仅记日志；
      // 真正生效确认等全员广播 push(分支3)来再动 UI。
      if (withdraw.msgId == Int64.ZERO) {
        XZLLLogger.i('🗑️ 群聊撤回请求已受理(成功 ack): code=$code');
        return;
      }

      // 分支3：全员广播 push（含请求方自己）。
      final msgId = ProtoConverterUtil.int64ToSnowflakeString(withdraw.msgId);
      final from = ProtoConverterUtil.int64ToSnowflakeString(withdraw.from);
      final groupId = ProtoConverterUtil.int64ToSnowflakeString(withdraw.groupId);
      final chatId = ChatIdUtils.generateGroupChatId(groupId);

      XZLLLogger.i('🗑️ 收到群聊撤回广播: msgId=$msgId, chatId=$chatId, from=$from');

      // 判断是对方撤回还是自己撤回
      if (from == _currentUserId) {
        await _databaseManager.withdrawMyMessage(chatId, msgId);
        // 自己的撤回广播即请求方的"成功确认"，清挂起态
        // （成功经下方 _messageStatusListener 的 withdraw 态上送 UI）
        _pendingGroupWithdrawMsgId = null;
      } else {
        await _databaseManager.withdrawMessage(chatId, msgId);
      }

      // 通知UI层（自己/对方撤回都走这条链路；UI 据此把气泡置为撤回态）
      _messageStatusListener?.call(msgId, XZLLMessageStatus.withdraw.code, msgId);
      _messageWithdrawnListener?.call(chatId, msgId);
    } catch (e) {
      XZLLLogger.e('❌ 解析群聊撤回消息失败: $e');
    }
  }

  /// 处理好友请求
  void _handleFriendRequest(ImProtoResponse protoResponse) {
    try {
      final request = FriendRequestPush.fromBuffer(protoResponse.payload);
      final requestId = ProtoConverterUtil.bytesToUuidString(request.requestId);
      final fromUserId = ProtoConverterUtil.int64ToSnowflakeString(request.fromUserId);

      XZLLLogger.i('📨 收到好友请求: requestId=$requestId, fromUserId=$fromUserId');
      _friendRequestPushListener?.call(request);
    } catch (e) {
      XZLLLogger.e('❌ 解析好友请求失败: $e');
    }
  }

  /// 处理好友响应
  void _handleFriendResponse(ImProtoResponse protoResponse) {
    try {
      final response = FriendResponsePush.fromBuffer(protoResponse.payload);
      final requestId = ProtoConverterUtil.bytesToUuidString(response.requestId);
      final fromUserId = ProtoConverterUtil.int64ToSnowflakeString(response.fromUserId);

      XZLLLogger.i('📬 收到好友响应: requestId=$requestId, fromUserId=$fromUserId, status=${response.status}');
      _friendResponsePushListener?.call(response);
    } catch (e) {
      XZLLLogger.e('❌ 解析好友响应失败: $e');
    }
  }

  /// 处理好友在线状态推送（PRESENCE_PUSH）
  void _handleFriendPresencePush(ImProtoResponse protoResponse) {
    try {
      final push = PresencePush.fromBuffer(protoResponse.payload);
      final fromUserId = ProtoConverterUtil.int64ToSnowflakeString(push.fromUserId);

      XZLLLogger.i('🟢 收到好友在线状态推送: from=$fromUserId, online=${push.online}');
      _friendPresenceListener?.call(fromUserId, push.online);
    } catch (e) {
      XZLLLogger.e('❌ 解析好友在线状态推送失败: $e');
    }
  }

  /// 连接关闭
  void _onDone() {
    XZLLLogger.w('🔌 连接已关闭');
    _updateConnectionStatus(XZLLConnectionStatus.disconnected);

    // ✅ 如果不是手动断开，则触发自动重连
    if (!_isManualDisconnect) {
      XZLLLogger.i('🔄 连接意外断开，准备自动重连...');
      _scheduleReconnect();
    } else {
      XZLLLogger.i('👋 手动断开连接，不进行重连');
    }
  }

  /// 连接错误
  void _onError(Object e, StackTrace stackTrace) {
    XZLLLogger.e('❌ 连接错误: $e', e, stackTrace);
    _updateConnectionStatus(XZLLConnectionStatus.disconnected);

    // ✅ 发生错误，触发自动重连
    if (!_isManualDisconnect) {
      XZLLLogger.i('🔄 连接出错，准备自动重连...');
      _scheduleReconnect();
    }
  }

  /// 更新连接状态
  void _updateConnectionStatus(XZLLConnectionStatus status) {
    if (_connectionStatus != status) {
      _connectionStatus = status;
      _connectionStatusController.add(status);
      XZLLLogger.i('连接状态更新: ${status.name}');
    }
  }

  // ==================== 自动重连机制 ====================

  /// 调度重连任务
  ///
  /// 使用指数退避算法计算重连延迟时间
  /// [immediate] 是否立即重连（用于特定场景）
  void _scheduleReconnect({bool immediate = false}) {
    // 如果已手动断开或正在连接，则不重连
    if (_isManualDisconnect || _connectionStatus == XZLLConnectionStatus.connecting) {
      XZLLLogger.d('⚠️ 不满足重连条件，跳过重连');
      return;
    }

    // 取消之前的重连任务
    _cancelReconnect();

    // 检查重连次数
    if (_reconnectAttempts >= _maxReconnectAttempts) {
      XZLLLogger.e('❌ 已达到最大重连次数 ($_maxReconnectAttempts)，停止重连');
      return;
    }

    _reconnectAttempts++;
    _updateConnectionStatus(XZLLConnectionStatus.reconnecting);

    // 计算重连延迟（指数退避：1s, 2s, 4s, 8s, 16s, 30s, 30s, ...）
    Duration delay;
    if (immediate) {
      delay = Duration.zero;
    } else {
      // 应用在后台时使用更长的重连间隔
      if (_isAppInBackground) {
        delay = Duration(seconds: 30);
      } else {
        // 前台时使用指数退避
        final exponent = _reconnectAttempts - 1;
        final delaySeconds = (1 << exponent).clamp(1, 30); // 2^n，最大30秒
        delay = Duration(seconds: delaySeconds);
      }
    }

    XZLLLogger.i('🔄 计划第 $_reconnectAttempts 次重连，延迟: ${delay.inSeconds}秒');

    _reconnectTimer = Timer(delay, () {
      _performReconnect();
    });
  }

  /// 执行重连
  void _performReconnect() {
    XZLLLogger.i('🔄 开始执行第 $_reconnectAttempts 次重连...');

    // 调用 connect 方法重新连接
    connect(
      _currentUserId,
      _token,
      _refreshToken,
      callback: (success, {errorMsg}) {
        if (success) {
          XZLLLogger.i('✅ 第 $_reconnectAttempts 次重连成功');
          // P1-5: 重连成功后自动同步离线消息，拉取断线期间错过的消息
          syncOfflineMessages();
        } else {
          XZLLLogger.w('⚠️ 第 $_reconnectAttempts 次重连失败: $errorMsg');
          // SEC-31: 失败先尝试 token 刷新（冷却保护），刷新成功换新 token
          // 立即重连；refreshToken 失效则停机并通知上层；网络异常按原退避。
          _handleReconnectFailure();
        }
      },
    );
  }

  /// 取消重连任务
  void _cancelReconnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    XZLLLogger.d('🚫 已取消重连定时器');
  }

  /// SEC-31: 重连失败后的分流——冷却期外先刷新 token：
  /// 成功 → updateToken + 重置退避立即重连；
  /// 服务端拒绝（refreshToken 失效）→ 停止重连 + 通知上层重新登录；
  /// 网络异常 → 按原退避继续（不误杀网络抖动场景）。
  Future<void> _handleReconnectFailure() async {
    if (_refreshToken.isEmpty) {
      _scheduleReconnect();
      return;
    }
    final last = _lastTokenRefreshAttempt;
    if (last != null &&
        DateTime.now().difference(last) < _tokenRefreshCooldown) {
      _scheduleReconnect();
      return;
    }
    if (_tokenRefreshInFlight) return;
    _tokenRefreshInFlight = true;
    _lastTokenRefreshAttempt = DateTime.now();
    try {
      final outcome = await _refreshTokenViaHttp();
      if (_isManualDisconnect) return;
      if (outcome != null) {
        updateToken(outcome.token);
        if (outcome.refreshToken.isNotEmpty) _refreshToken = outcome.refreshToken;
        _reconnectAttempts = 0;
        XZLLLogger.i('🔄 SEC-31: token 刷新成功，换新 token 立即重连');
        _scheduleReconnect(immediate: true);
      } else {
        XZLLLogger.w(
            '🔄 SEC-31: refreshToken 已被服务端拒绝，停止自动重连——请重新登录');
        _cancelReconnect();
        _updateConnectionStatus(XZLLConnectionStatus.disconnected);
        _tokenInvalidListener?.call();
      }
    } catch (e) {
      XZLLLogger.w('🔄 SEC-31: token 刷新网络异常（$e），按原退避继续重连');
      _scheduleReconnect();
    } finally {
      _tokenRefreshInFlight = false;
    }
  }

  /// SEC-31: 调用 auth 服务刷新端点。返回 null=服务端明确拒绝；
  /// 网络异常向上抛出。deviceType 从现有 access token 的 device_type
  /// claim 解析（JWT payload 仅 base64，无需验签——读自己的非敏感字段），
  /// 解析失败回退 1（Android）。
  Future<XZLLTokenRefreshOutcome?> _refreshTokenViaHttp() async {
    if (refreshTokenOverride != null) {
      return refreshTokenOverride!(_refreshToken);
    }
    final uri = Uri.parse('${_config!.baseUrl}/im-auth/oauth/refresh');
    final resp = await http
        .post(uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'refreshToken': _refreshToken,
              'deviceType': _deviceTypeFromToken(),
            }))
        .timeout(const Duration(seconds: 10));
    final body = jsonDecode(resp.body);
    if (body is Map && body['code'] == 1 && body['data'] is Map) {
      final data = body['data'] as Map;
      final token = data['token'];
      if (token is String && token.isNotEmpty) {
        final refresh = data['refreshToken'];
        return XZLLTokenRefreshOutcome(
          token: token,
          refreshToken: refresh is String ? refresh : '',
        );
      }
    }
    return null;
  }

  /// SEC-31: 从现有 access token 的 JWT payload 读 device_type claim。
  int _deviceTypeFromToken() {
    try {
      final parts = _token.split('.');
      if (parts.length < 2) return 1;
      final normalized = parts[1] + '=' * ((4 - parts[1].length % 4) % 4);
      final payload =
          jsonDecode(utf8.decode(base64Url.decode(normalized)));
      if (payload is Map && payload['device_type'] is int) {
        return payload['device_type'] as int;
      }
    } catch (_) {}
    return 1;
  }

  // ==================== 已读回执 & 输入状态 ====================

  /// 发送已读回执（C2C_ACK类型，status=4）
  ///
  /// [chatId] 会话ID
  /// [lastReadMsgId] 最后已读消息的服务端ID
  /// [chatType] 会话类型：1=C2C单聊（默认），2=群聊
  void sendReadReceipt(String chatId, String lastReadMsgId, {int chatType = 1}) {
    if (!isConnected) {
      XZLLLogger.w('未连接到服务器，无法发送已读回执');
      return;
    }
    if (lastReadMsgId.isEmpty) {
      XZLLLogger.w('lastReadMsgId为空，跳过已读回执');
      return;
    }
    try {
      String toUserId = '0';
      if (chatType == 2) {
        // 群聊：从复合chatId中解析groupId（格式: bizType-2-groupId）
        final parts = chatId.split('-');
        if (parts.length >= 3) {
          toUserId = parts[2]; // groupId
        }
      } else {
        // C2C：从复合chatId中解析对方userId（格式: bizType-chatType-smallUserId-bigUserId）
        final parts = chatId.split('-');
        if (parts.length >= 4) {
          final id1 = parts[2];
          final id2 = parts[3];
          toUserId = (id1 == _currentUserId) ? id2 : id1;
        }
      }

      final readReceiptReq = ReadReceiptReq(
        chatId: _chatIdToNumeric(chatId),
        fromUserId: ProtoConverterUtil.snowflakeStringToInt64(_currentUserId),
        toUserId: ProtoConverterUtil.snowflakeStringToInt64(toUserId),
        lastReadMsgId: ProtoConverterUtil.snowflakeStringToInt64(lastReadMsgId),
        chatType: chatType,
      );

      final protoRequest = ImProtoRequest(
        type: MsgType.READ_RECEIPT,
        payload: readReceiptReq.writeToBuffer(),
      );

      final bytes = protoRequest.writeToBuffer();
      _channel?.sink.add(bytes);

      XZLLLogger.i('✓ 已读回执已发送: chatId=$chatId, lastReadMsgId=$lastReadMsgId, chatType=$chatType');
    } catch (e) {
      XZLLLogger.e('❌ 发送已读回执失败: $e');
    }
  }

  // ==================== 音视频通话信令 ====================

  /// 发起通话信令（CALL_OFFER）
  void sendCallOffer({
    required String toUserId,
    required int callType,
    required String roomName,
    required String sessionId,
    String fromUserName = '',
    String fromUserAvatar = '',
  }) {
    if (!isConnected) {
      XZLLLogger.w('未连接到服务器，无法发起通话');
      return;
    }
    if (!ProtoConverterUtil.isValidSnowflakeId(sessionId)) {
      XZLLLogger.e('❌ 通话邀请 sessionId 非法($sessionId)，已拦截不发送（D3：不静默归零）');
      throw ArgumentError('非法 sessionId: $sessionId');
    }
    try {
      final req = CallOfferReq(
        sessionId: ProtoConverterUtil.snowflakeStringToInt64(sessionId),
        from: ProtoConverterUtil.snowflakeStringToInt64(_currentUserId),
        to: ProtoConverterUtil.snowflakeStringToInt64(toUserId),
        callType: callType,
        roomName: roomName,
        time: Int64(DateTime.now().millisecondsSinceEpoch),
        fromUserName: fromUserName,
        fromUserAvatar: fromUserAvatar,
      );
      final protoRequest = ImProtoRequest(
        type: MsgType.CALL_OFFER,
        payload: req.writeToBuffer(),
      );
      _channel?.sink.add(protoRequest.writeToBuffer());
      XZLLLogger.i('📞 通话邀请已发送: to=$toUserId, callType=$callType, room=$roomName');
    } catch (e) {
      XZLLLogger.e('❌ 发送通话邀请失败: $e');
    }
  }

  /// 接听通话信令（CALL_ANSWER）
  void sendCallAnswer({
    required String sessionId,
    required String fromUserId,
    required String toUserId,
    int action = 1,
  }) {
    if (!isConnected) {
      XZLLLogger.w('未连接到服务器，无法发送通话应答');
      return;
    }
    if (!ProtoConverterUtil.isValidSnowflakeId(sessionId)) {
      XZLLLogger.e('❌ 通话应答 sessionId 非法($sessionId)，已拦截不发送（D3：不静默归零）');
      throw ArgumentError('非法 sessionId: $sessionId');
    }
    try {
      final req = CallAnswerReq(
        sessionId: ProtoConverterUtil.snowflakeStringToInt64(sessionId),
        from: ProtoConverterUtil.snowflakeStringToInt64(fromUserId),
        to: ProtoConverterUtil.snowflakeStringToInt64(toUserId),
        action: action,
        time: Int64(DateTime.now().millisecondsSinceEpoch),
      );
      final protoRequest = ImProtoRequest(
        type: MsgType.CALL_ANSWER,
        payload: req.writeToBuffer(),
      );
      _channel?.sink.add(protoRequest.writeToBuffer());
      XZLLLogger.i('📞 通话应答已发送: to=$toUserId, sessionId=$sessionId');
    } catch (e) {
      XZLLLogger.e('❌ 发送通话应答失败: $e');
    }
  }

  /// 拒绝通话信令（CALL_REJECT）
  void sendCallReject({
    required String sessionId,
    required String fromUserId,
    required String toUserId,
    int reason = 1,
  }) {
    if (!isConnected) {
      XZLLLogger.w('未连接到服务器，无法拒绝通话');
      return;
    }
    if (!ProtoConverterUtil.isValidSnowflakeId(sessionId)) {
      XZLLLogger.e('❌ 通话拒绝 sessionId 非法($sessionId)，已拦截不发送（D3：不静默归零）');
      throw ArgumentError('非法 sessionId: $sessionId');
    }
    try {
      final req = CallRejectReq(
        sessionId: ProtoConverterUtil.snowflakeStringToInt64(sessionId),
        from: ProtoConverterUtil.snowflakeStringToInt64(fromUserId),
        to: ProtoConverterUtil.snowflakeStringToInt64(toUserId),
        reason: reason,
        time: Int64(DateTime.now().millisecondsSinceEpoch),
      );
      final protoRequest = ImProtoRequest(
        type: MsgType.CALL_REJECT,
        payload: req.writeToBuffer(),
      );
      _channel?.sink.add(protoRequest.writeToBuffer());
      XZLLLogger.i('📞 通话拒绝已发送: to=$toUserId, reason=$reason');
    } catch (e) {
      XZLLLogger.e('❌ 发送通话拒绝失败: $e');
    }
  }

  /// 结束通话信令（CALL_END）
  void sendCallEnd({
    required String sessionId,
    required String fromUserId,
    required String toUserId,
    int duration = 0,
  }) {
    if (!isConnected) {
      XZLLLogger.w('未连接到服务器，无法结束通话');
      return;
    }
    if (!ProtoConverterUtil.isValidSnowflakeId(sessionId)) {
      XZLLLogger.e('❌ 通话结束 sessionId 非法($sessionId)，已拦截不发送（D3：不静默归零）');
      throw ArgumentError('非法 sessionId: $sessionId');
    }
    try {
      final req = CallEndReq(
        sessionId: ProtoConverterUtil.snowflakeStringToInt64(sessionId),
        from: ProtoConverterUtil.snowflakeStringToInt64(fromUserId),
        to: ProtoConverterUtil.snowflakeStringToInt64(toUserId),
        duration: duration,
        time: Int64(DateTime.now().millisecondsSinceEpoch),
      );
      final protoRequest = ImProtoRequest(
        type: MsgType.CALL_END,
        payload: req.writeToBuffer(),
      );
      _channel?.sink.add(protoRequest.writeToBuffer());
      XZLLLogger.i('📞 通话结束已发送: to=$toUserId, duration=${duration}s');
    } catch (e) {
      XZLLLogger.e('❌ 发送通话结束失败: $e');
    }
  }

  /// 将chatId转换为Int64（用于proto字段）
  ///
  /// 如果chatId是纯数字字符串（雪花ID），直接解析；
  /// 如果是复合格式（如 "100-1-123-456"），无法转为有意义的Int64，返回ZERO。
  /// 后端通过 fromUserId + toUserId 定位会话，chatId字段仅作辅助。
  static Int64 _chatIdToNumeric(String chatId) {
    if (chatId.isEmpty) return Int64.ZERO;
    final parsed = int.tryParse(chatId);
    if (parsed != null) {
      return Int64(parsed);
    }
    return Int64.ZERO;
  }

  /// 输入状态节流Timer
  Timer? _typingThrottleTimer;

  /// 发送输入状态通知（3秒节流）
  ///
  /// [toUserId] 接收方用户ID
  /// [typingType] 输入类型（0: 停止输入, 1: 正在输入文本, 2: 正在录制语音）
  void notifyTyping(String toUserId, int typingType) {
    if (!isConnected) {
      XZLLLogger.w('未连接到服务器，无法发送输入状态');
      return;
    }
    if (toUserId.isEmpty) return;

    // 3秒节流：如果Timer还在运行，跳过本次发送
    if (_typingThrottleTimer?.isActive ?? false) {
      XZLLLogger.d('⏳ 输入状态节流中，跳过本次发送');
      return;
    }

    try {
      final typingReq = TypingStatusReq(
        fromUserId: ProtoConverterUtil.snowflakeStringToInt64(_currentUserId),
        toUserId: ProtoConverterUtil.snowflakeStringToInt64(toUserId),
        typingType: typingType,
        chatType: 1, // 1=C2C, 2=群聊
      );

      final protoRequest = ImProtoRequest(
        type: MsgType.TYPING_STATUS,
        payload: typingReq.writeToBuffer(),
      );

      final bytes = protoRequest.writeToBuffer();
      _channel?.sink.add(bytes);

      XZLLLogger.i('⌨️ 输入状态已发送: to=$toUserId, type=$typingType');

      // 启动3秒节流Timer
      _typingThrottleTimer = Timer(const Duration(seconds: 3), () {
        XZLLLogger.d('⏳ 输入状态节流Timer结束');
      });
    } catch (e) {
      XZLLLogger.e('❌ 发送输入状态失败: $e');
    }
  }

  /// 释放资源
  void dispose() {
    _cancelReconnect();
    _typingThrottleTimer?.cancel();
    for (final timer in _messageRetryTimers.values) {
      timer.cancel();
    }
    _messageRetryTimers.clear();
    disconnect();
    _connectionStatusController.close();
    _offlineSyncController.close();
    _messageCache.clear();
    _pendingSends.clear();
    XZLLLogger.i('SDK资源已释放');
  }

  // ==================== Fix 1+2+3+4+5+6: 消息重试基础设施 ====================

  /// Fix 3: 将消息标记为发送失败（写入 DB + 通知客户端）
  ///
  /// [bizCode] 可选业务码：仅群发失败链路（GROUP_SEND code≠1）透传服务端
  /// ImProtoResponse.code（如 -5=MUTED 被禁言），其余失败链路为 null。
  /// 经回调第 4 参上送客户端，供其区分失败原因。
  Future<void> _markMessageFailed(String clientMsgId, String chatId, {int? bizCode}) async {
    try {
      await _databaseManager.updateMessageStatus(clientMsgId, XZLLMessageStatus.sendFailed.code);
      _pendingSends.remove(clientMsgId);
      // 通知客户端层更新 UI（从转圈变为红色叹号）
      _messageStatusListener?.call(clientMsgId, XZLLMessageStatus.sendFailed.code, null, bizCode);
      XZLLLogger.w('⚠️ 消息标记为失败: $clientMsgId, bizCode=$bizCode');
    } catch (e) {
      XZLLLogger.e('❌ 标记消息失败异常: $e');
    }
  }

  /// Fix 6: 将消息加入待发队列（离线时调用）
  void _enqueuePendingSend(String clientMsgId, String chatId) {
    _pendingSends[clientMsgId] = _PendingSendTask(
      clientMsgId: clientMsgId,
      chatId: chatId,
      retryCount: 0,
    );
  }

  /// Fix 5: 连接成功后冲刷所有待发消息
  Future<void> _flushPendingMessages() async {
    if (_pendingSends.isEmpty) return;
    XZLLLogger.i('📤 开始冲刷待发消息队列: ${_pendingSends.length} 条');

    final tasks = _pendingSends.values.toList();
    for (final task in tasks) {
      // 逐个重发（串行，避免 WS 拥塞）
      await _executeRetrySend(task);
    }
  }

  /// Fix 1: 调度消息重试（指数退避）
  void _scheduleMessageRetry(_PendingSendTask task) {
    if (task.retryCount >= _maxMessageRetry) {
      XZLLLogger.w('[SDK] ⚠️ 消息已达最大重试次数: ${task.clientMsgId}');
      _markMessageFailed(task.clientMsgId, task.chatId);
      return;
    }

    // 未连接时不调度重试，留在队列等下次重连冲刷
    if (!isConnected) {
      XZLLLogger.d('[SDK] ⏳ 未连接，跳过重试调度: ${task.clientMsgId}');
      return;
    }

    // 指数退避: 2s, 4s, 8s
    final delaySeconds = 2 << task.retryCount; // 2, 4, 8
    XZLLLogger.i('[SDK] 🔄 调度消息重试: ${task.clientMsgId}, 第${task.retryCount + 1}次, 延迟${delaySeconds}s');

    // 为每条消息创建独立的重试定时器
    _messageRetryTimers[task.clientMsgId]?.cancel();
    _messageRetryTimers[task.clientMsgId] = Timer(Duration(seconds: delaySeconds), () {
      _messageRetryTimers.remove(task.clientMsgId);
      _executeRetrySend(task);
    });
  }

  /// 执行单条消息的重试发送
  Future<void> _executeRetrySend(_PendingSendTask task) async {
    if (!isConnected) {
      // 还没连上，留在队列里等下次重连，不消耗重试次数
      XZLLLogger.d('[SDK] ⏳ 未连接，跳过重试: ${task.clientMsgId}');
      return;
    }

    final message = await _databaseManager.getMessageByClientMsgId(task.clientMsgId);
    if (message == null) {
      XZLLLogger.w('⚠️ 重试消息不存在: ${task.clientMsgId}');
      _pendingSends.remove(task.clientMsgId);
      return;
    }

    // 如果消息已经成功（被其他路径处理了），跳过
    if (message.status != XZLLMessageStatus.sending &&
        message.status != XZLLMessageStatus.sendFailed) {
      _pendingSends.remove(task.clientMsgId);
      return;
    }

    // 更新 DB 状态回 sending
    await _databaseManager.updateMessageStatus(task.clientMsgId, XZLLMessageStatus.sending.code);
    // 通知客户端层正在重试
    _messageStatusListener?.call(task.clientMsgId, XZLLMessageStatus.sending.code, null);

    final sent = await _sendWsOnly(message);
    if (sent) {
      _pendingSends.remove(task.clientMsgId);
      XZLLLogger.i('✅ 消息重试发送成功: ${task.clientMsgId}');
    } else {
      task.retryCount++;
      _pendingSends[task.clientMsgId] = task;
      _scheduleMessageRetry(task);
    }
  }

  /// 通过 WS 发送已序列化的字节（首次发送）。
  ///
  /// 成功返回 true。若 sink.add 抛异常（底层 WS 写失败，如连接正在关闭），
  /// 复用离线重试基础设施：入待发队列 + 调度指数退避重试（2/4/8s，最多 [_maxMessageRetry] 次），
  /// 超限后由 [_scheduleMessageRetry] 标记 sendFailed。返回 false（已入队，UI 保持转圈）。
  /// 与离线入队契约一致：此时 callback 仍上报“已接收”，状态机由后续 ACK / 重试 / 终态驱动。
  /// 注意：DB 写入失败（发生在调用本方法之前）仍由各 send 方法的 catch 直接 _markMessageFailed，
  /// 因为消息未落库无法重试；本方法只兜底 WS 写失败。
  bool _trySendBytesOrEnqueue(List<int> bytes, String clientMsgId, String chatId) {
    try {
      _channel?.sink.add(bytes);
      return true;
    } catch (e) {
      XZLLLogger.e('❌ WS 首次发送失败，进入重试队列: clientMsgId=$clientMsgId, $e');
      _enqueuePendingSend(clientMsgId, chatId);
      _scheduleMessageRetry(_pendingSends[clientMsgId]!);
      return false;
    }
  }

  /// 仅通过 WS 发送消息（不存 DB、不上传，用于重试）
  Future<bool> _sendWsOnly(XZLLIMMessage message) async {
    if (!isConnected) return false;
    try {
      if (message.groupId != null && message.groupId!.isNotEmpty) {
        final sendReq = GroupSendReq(
          msgId: Int64.ZERO,
          from: ProtoConverterUtil.snowflakeStringToInt64(_currentUserId),
          groupId: ProtoConverterUtil.snowflakeStringToInt64(message.groupId!),
          format: message.type,
          content: message.content,
          time: Int64(message.timestamp.millisecondsSinceEpoch),
        );
        final protoRequest = ImProtoRequest(
          type: MsgType.GROUP_SEND,
          payload: sendReq.writeToBuffer(),
        );
        _channel?.sink.add(protoRequest.writeToBuffer());
      } else {
        final sendReq = C2CSendReq(
          clientMsgId: ProtoConverterUtil.uuidStringToBytes(message.clientMsgId),
          msgId: Int64.ZERO,
          from: ProtoConverterUtil.snowflakeStringToInt64(_currentUserId),
          to: ProtoConverterUtil.snowflakeStringToInt64(message.toUserId),
          format: message.type,
          content: message.content,
          time: Int64(message.timestamp.millisecondsSinceEpoch),
        );
        final protoRequest = ImProtoRequest(
          type: MsgType.C2C_SEND,
          payload: sendReq.writeToBuffer(),
        );
        _channel?.sink.add(protoRequest.writeToBuffer());
      }
      return true;
    } catch (e) {
      XZLLLogger.e('❌ WS发送失败: $e');
      return false;
    }
  }

  /// Fix 2+4: 重发消息（公开方法，客户端重试按钮调用）
  ///
  /// 从 DB 读取消息，直接通过 WS 重发（跳过上传），媒体消息不重复上传。
  Future<void> resendMessage(String clientMsgId, {XZLLMessageSendCallback? callback}) async {
    try {
      final message = await _databaseManager.getMessageByClientMsgId(clientMsgId);
      if (message == null) {
        callback?.call(false, errorMsg: '消息不存在');
        return;
      }

      // 从 pending 队列中移除（避免和自动重试冲突）
      _pendingSends.remove(clientMsgId);

      // 更新状态为 sending，同时更新时间戳为当前时间（重发算最新消息）
      final now = DateTime.now();
      await _databaseManager.updateMessageStatus(
        clientMsgId, XZLLMessageStatus.sending.code,
        timestamp: now.millisecondsSinceEpoch,
      );

      // 用新时间戳重建消息对象
      final updatedMessage = XZLLIMMessage(
        clientMsgId: message.clientMsgId,
        msgId: message.msgId,
        fromUserId: message.fromUserId,
        toUserId: message.toUserId,
        content: message.content,
        type: message.type,
        timestamp: now,
        status: XZLLMessageStatus.sending,
        chatId: message.chatId,
        groupId: message.groupId,
      );

      if (!isConnected) {
        // 未连接则入队
        _enqueuePendingSend(clientMsgId, message.chatId);
        callback?.call(true, clientMsgId: clientMsgId, content: message.content);
        return;
      }

      final sent = await _sendWsOnly(updatedMessage);
      if (sent) {
        XZLLLogger.i('✅ 消息重发成功: $clientMsgId');
        callback?.call(true, clientMsgId: clientMsgId, content: message.content);
      } else {
        await _markMessageFailed(clientMsgId, message.chatId);
        callback?.call(false, errorMsg: '重发失败');
      }
    } catch (e) {
      XZLLLogger.e('❌ 重发消息异常: $e');
      callback?.call(false, errorMsg: e.toString());
    }
  }

  /// 更新消息状态（公开方法，客户端层可直接修改本地 DB 中的消息状态）
  Future<void> updateMessageStatus(String clientMsgId, int status) async {
    await _databaseManager.updateMessageStatus(clientMsgId, status);
  }

  /// 清空媒体缓存
  Future<void> clearMediaCache() async {
    await _mediaDownloadManager.clearCache();
  }

  /// 获取视频本地缓存路径，未缓存返回 null
  String? getLocalVideoPath(String videoUrl) {
    return _mediaDownloadManager.getLocalVideoPath(videoUrl);
  }

  /// 缓存视频到本地（播放成功后调用）
  Future<String?> cacheVideo(String videoUrl, String msgId, String chatId) async {
    return _mediaDownloadManager.cacheVideo(videoUrl, msgId, chatId);
  }

  // ==================== 消息去重机制 ====================

  /// 检查消息是否重复
  bool _isDuplicateMessage({String? msgId, String? clientMsgId}) {
    _evictExpiredMessageCacheEntries();

    if (msgId != null && msgId.isNotEmpty && _messageCache.containsKey('s:$msgId')) {
      return true;
    }
    if (clientMsgId != null && clientMsgId.isNotEmpty && _messageCache.containsKey('c:$clientMsgId')) {
      return true;
    }
    return false;
  }

  /// 添加消息ID到缓存
  void _addToMessageCache({String? msgId, String? clientMsgId}) {
    _evictExpiredMessageCacheEntries();

    void addKey(String key) {
      if (_messageCache.length >= _maxCacheSize) {
        final oldestKey = _messageCache.keys.first;
        _messageCache.remove(oldestKey);
        XZLLLogger.d('🗑️ 去重缓存已满，删除最旧条目: $oldestKey');
      }
      _messageCache[key] = DateTime.now().millisecondsSinceEpoch;
    }

    if (msgId != null && msgId.isNotEmpty) {
      addKey('s:$msgId');
    }
    if (clientMsgId != null && clientMsgId.isNotEmpty) {
      addKey('c:$clientMsgId');
    }
  }

  void _evictExpiredMessageCacheEntries() {
    if (_messageCache.isEmpty) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    final expiredKeys = _messageCache.entries
        .where((entry) => now - entry.value > _messageCacheTtlMs)
        .map((entry) => entry.key)
        .toList();

    for (final key in expiredKeys) {
      _messageCache.remove(key);
    }
  }
}

/// 待发消息任务
class _PendingSendTask {
  final String clientMsgId;
  final String chatId;
  int retryCount;

  _PendingSendTask({
    required this.clientMsgId,
    required this.chatId,
    required this.retryCount,
  });
}


/// SEC-31: token 刷新成功结果（新访问令牌 + 轮换后的新刷新令牌）。
@visibleForTesting
class XZLLTokenRefreshOutcome {
  final String token;
  final String refreshToken;
  const XZLLTokenRefreshOutcome({required this.token, required this.refreshToken});
}
