import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_config_env.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/app_event.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/screens/conversation/utils/local_conversation_mapper.dart';
import 'package:xzll_im_flutter_client/models/domain/call_offer_message.dart';
import 'package:xzll_im_flutter_client/models/domain/friend_request_push_message.dart';
import 'package:xzll_im_flutter_client/models/domain/message_status_changed_model.dart';
import 'package:xzll_im_flutter_client/models/enum/message_status.dart';
import 'package:xzll_im_flutter_client/models/enum/message_type.dart';
import 'package:xzll_im_flutter_client/models/enum/web_socket_status.dart';
import 'package:xzll_im_flutter_client/services/badge_service.dart';
import 'package:xzll_im_flutter_client/services/local_data_cleaner.dart';
import 'package:xzll_im_flutter_client/utils/auth_tools.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/services/conversation_service.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/sender_display_name.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_logic.dart';
import 'package:xzll_im_flutter_client/services/media_preprocess_service.dart';
import 'package:xzll_im_flutter_client/services/call_manager_service.dart';
import 'package:xzll_im_flutter_client/utils/call_unread_policy.dart';
import 'package:xzll_im_flutter_client/utils/uuid_generator.dart' as app_uuid;
import 'package:xzll_im_sdk/xzll_im_sdk.dart';
import 'package:fixnum/fixnum.dart';
// feat-call-group 6.2：通话 proto 用客户端重生成版（含 CallPush/CallEndReq 群字段），
// SDK 包 export 的旧 pb 缺 groupId/scene，别名 import 避免同名冲突；SDK 代码不改。
import 'package:xzll_im_flutter_client/generated/protos/im_message.pb.dart'
    as call_pb;

// 用于Completer的类型别名
typedef MessageCompleter = Completer<ChatMessage?>;

/// IM SDK 管理类
///
/// 包装 XZLLIMClient，提供与现有代码兼容的接口
class IMSDKManager extends GetxService {
  static IMSDKManager get to => Get.find();

  // SDK客户端
  final XZLLIMClient _imClient = XZLLIMClient();

  // AppData
  AppData get _appData => Get.find<AppData>();

  // 是否已初始化
  bool _isInitialized = false;
  bool get isInitialized => _isInitialized;
  final MediaPreprocessService _mediaPreprocessService =
      MediaPreprocessService();

  // 应用是否在后台
  bool _isAppInBackground = false;
  bool _isSyncingCrossDeviceHistory = false;
  bool _hasConnectedOnce = false; // 标记是否已完成首次连接

  // 消息发送完成回调流
  final _messageStatusController =
      StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get messageStatusStream =>
      _messageStatusController.stream;

  /// 媒体下载完成通知流，UI 层可监听以刷新消息气泡
  Stream<MapEntry<String, String>> get onMediaDownloadComplete =>
      _imClient.onMediaDownloadComplete;

  // ✅ 已发送ACK的消息记录（用于去重）
  final _sentAckMessages = <String>{};
  static const int _maxAckCacheSize = 500;

  @override
  void onInit() {
    super.onInit();
    info('IMSDKManager 初始化');
  }

  /// 初始化SDK
  Future<void> init() async {
    if (_isInitialized) {
      info('SDK已经初始化，跳过');
      return;
    }

    try {
      // 1. 创建配置（地址取环境配置单一事实源，勿用 SDK 默认值——那是旧云服务器地址）
      final server = AppConfigEnv.serverConfig;
      final config = XZLLIMConfig.dev(
        appId: 'xzll-im-client',
        baseUrl: server.baseUrl,
        wsBaseUrl: server.wsBaseUrl,
      );

      // 2. 初始化SDK
      _imClient.init(config);

      // 3. 监听连接状态
      _imClient.connectionStatusStream.listen((status) {
        _handleConnectionStatusChange(status);
      });

      // 4. 设置消息监听
      _imClient.setMessageListener(_onMessageReceived);

      // 5. 设置消息状态监听
      _imClient.setMessageStatusListener(_onMessageStatusChanged);

      // 5.2 设置群聊撤回结果监听（治假成功：服务端拒绝时上报 UI）
      _imClient.setGroupWithdrawResultListener(_onGroupWithdrawResult);

      // 5.4 设置单聊撤回监听（接收端：实时把会话列表 lastMessage 更新为撤回文案）
      _imClient.setMessageWithdrawnListener((chatId, msgId) {
        AppEvent.onMessageWithdrawn.add({'chatId': chatId, 'msgId': msgId});
      });

      // 5.1 设置好友申请/响应推送监听
      _imClient.setFriendRequestPushListener(_onFriendRequestPush);
      _imClient.setFriendResponsePushListener(_onFriendResponsePush);

      // 6. 设置已读回执监听
      _imClient.setReadReceiptListener(_onReadReceiptReceived);

      // 7. 设置输入状态监听
      _imClient.setTypingStatusListener(_onTypingStatusReceived);

      // 8. SEC-31: WS 重连侧 refreshToken 已失效（SDK 停止自动重连后通知）——
      //    清本地认证态并回登录页（复用 splash 失效路径，含断开 WS 防僵尸连接）。
      _imClient.setTokenInvalidListener(() async {
        warning('🔄 SEC-31: refreshToken 已失效，清理本地状态并回登录页');
        try {
          final userId = _appData.user.value.id;
          await AuthTools.clearAuthState();
          if (userId.isNotEmpty) {
            await LocalDataCleaner.clearUserData(userId);
          }
          disconnect();
          Get.offAllNamed(RouterName.login);
        } catch (e) {
          error('SEC-31 tokenInvalid 处理异常: $e');
        }
      });

      // 7.1 设置好友在线状态监听（CH7W-057 实时推送）
      _imClient.setFriendPresenceListener(_onFriendPresenceReceived);

      // 8. 设置通话信令监听
      _imClient.setCallSignalingListener(_onCallSignalingReceived);

      // 9. 监听离线消息同步完成（重连后刷新UI）
      _imClient.onOfflineSyncComplete.listen((_) {
        _onOfflineSyncComplete();
      });

      _isInitialized = true;
      info('✅ IM SDK 初始化成功');
    } catch (e, s) {
      error('❌ IM SDK 初始化失败: $e', s);
      rethrow;
    }
  }

  /// 连接服务器
  Future<void> connect() async {
    if (!_isInitialized) {
      error('SDK未初始化');
      return;
    }

    final userId = _appData.user.value.id;
    final token = _appData.token.value;
    final refreshToken = _appData.refreshToken.value;

    if (userId.isEmpty || token.isEmpty) {
      error('用户未登录，无法连接IM服务器');
      return;
    }

    info('🔗 开始连接IM服务器...', tag: 'im', fields: {'userId': userId});
    AppEvent.webSocketStatus.add(WebSocketStatus.connecting);

    await _imClient.connect(
      userId,
      token,
      refreshToken,
      callback: (success, {errorMsg}) {
        if (success) {
          info('✅ IM服务器连接成功', tag: 'im', fields: {'userId': userId});
          // 连接成功后刷新Badge（角标未读数）
          _refreshBadgeOnConnected();
        } else {
          errorDetailed(
            '❌ IM服务器连接失败: $errorMsg',
            tag: 'im',
            fields: {'userId': userId},
          );
          AppEvent.webSocketStatus.add(WebSocketStatus.disconnected);
        }
      },
    );
  }

  /// 断开连接
  void disconnect() {
    info('🔌 断开IM服务器连接', tag: 'im');
    _imClient.disconnect();
  }

  /// 设置当前打开的会话ID（用于上下文感知ACK）
  ///
  /// 当用户打开聊天界面时调用此方法，SDK会自动根据会话打开状态发送已读/未读ACK
  void setCurrentOpenChatId(String chatId) {
    _imClient.setCurrentOpenChatId(chatId);
    info('📌 设置当前打开会话: $chatId');
  }

  /// 打开一个聊天会话（推荐使用）⭐
  ///
  /// 返回一个[ChatSessionManager]实例，退出时调用[close]方法
  /// SDK会自动根据会话状态发送已读/未读ACK
  ///
  /// 使用示例：
  /// ```dart
  /// // 进入聊天窗口
  /// final session = _imSdkManager.openChatSession(chatId);
  ///
  /// // 退出聊天窗口
  /// session.close();
  /// ```
  ChatSessionManager openChatSession(String chatId) {
    return _imClient.openChatSession(chatId);
  }

  /// 通用发送回调处理（所有消息类型复用）
  void _handleSendCallback({
    required ChatMessage message,
    required bool success,
    String? clientMsgId,
    String? serverMsgId,
    String? content,
    String? errorMsg,
    required Completer<ChatMessage?> completer,
  }) {
    if (success) {
      info(
        '✅ 消息已发送: type=${message.type}, clientMsgId=$clientMsgId, serverMsgId=$serverMsgId',
        tag: 'im',
        fields: {
          'chatId': message.chatId,
          'clientMsgId': clientMsgId,
          'serverMsgId': serverMsgId,
          'type': message.type,
        },
      );

      final isGroupMsg =
          message.chatId.isNotEmpty && ChatIdUtils.isGroupChat(message.chatId);
      final initialStatus = isGroupMsg
          ? MessageStatus.serverReceived
          : MessageStatus.sending;

      // ✅ 用SDK返回的clientMsgId更新message对象
      final updatedMessage = message.copyWith(
        clientMsgId: clientMsgId ?? '',
        msgId: serverMsgId ?? '',
        content: content ?? message.content,
        status: initialStatus,
      );

      // 群聊协议当前没有可靠的 clientMsgId 回执链路，先直接落为已送达，避免 UI 长时间卡在发送中。
      if (!isGroupMsg) {
        AppEvent.onMessageStatusChanged.add(
          MessageStatusChangedModel(
            messageId: clientMsgId ?? '',
            messageStatus: MessageStatus.sending,
          ),
        );
      }

      // ✅ 触发会话更新事件（显示自己发送的最新消息）
      final currentUserId = _appData.user.value.id;
      final conversation = Conversation(
        name: isGroupMsg ? '' : message.toUserId,
        headImage: 'assets/other_headImage.png',
        lastMessage: _formatLastMessage(updatedMessage),
        timestamp: updatedMessage.timestamp.millisecondsSinceEpoch.toString(),
        userId: currentUserId,
        unreadCount: 0, // 自己发送的消息不算未读
        targetUserId: isGroupMsg ? null : message.toUserId,
        targetUserName: isGroupMsg ? null : message.toUserId,
        targetUserAvatar: isGroupMsg ? null : 'assets/other_headImage.png',
        lastMsgFormat: updatedMessage.type,
        lastMsgId: clientMsgId ?? '',
        lastMsgTime: updatedMessage.timestamp.millisecondsSinceEpoch,
        chatId: message.chatId,
        chatType: isGroupMsg ? 2 : 1,
        groupId: isGroupMsg ? message.toUserId : null,
        lastMessageSenderName: isGroupMsg ? '我'.tr : null,
      );

      AppEvent.onConversationUpdated.add(conversation);
      info(
        '✅ 已触发会话更新事件: type=${updatedMessage.type}',
        tag: 'im',
        fields: {'chatId': updatedMessage.chatId, 'type': updatedMessage.type},
      );

      completer.complete(updatedMessage);
    } else {
      errorDetailed(
        '❌ 消息发送失败: type=${message.type}, error=$errorMsg',
        tag: 'im',
        fields: {
          'chatId': message.chatId,
          'clientMsgId': message.clientMsgId,
          'type': message.type,
        },
      );
      completer.complete(null);
    }
  }

  /// 发送消息 — 根据 message.type 分派到对应SDK发送方法
  Future<ChatMessage?> sendMessage(ChatMessage message) async {
    // Fix 6: SDK 层已处理离线排队，不再在这里提前拒绝
    // 系统消息(9)和撤回消息(10)不走C2C发送
    if (message.type == MessageType.system.code ||
        message.type == MessageType.recall.code) {
      info('⚠️ 系统消息/撤回消息不支持主动发送: type=${message.type}');
      return null;
    }

    try {
      final messageToSend = message.clientMsgId.isNotEmpty
          ? message
          : message.copyWith(
              clientMsgId: app_uuid.UuidGenerator.generateClientMsgId(),
            );

      info(
        '[IMSDK] 📤 发送消息: type=${messageToSend.type}, clientMsgId=${messageToSend.clientMsgId}, chatId=${messageToSend.chatId}, content长度=${messageToSend.content.length}',
      );
      final completer = Completer<ChatMessage?>();

      // ✅ 通用回调
      void callback(
        bool success, {
        String? clientMsgId,
        String? serverMsgId,
        String? content,
        String? errorMsg,
      }) {
        _handleSendCallback(
          message: messageToSend,
          success: success,
          clientMsgId: clientMsgId,
          serverMsgId: serverMsgId,
          content: content,
          errorMsg: errorMsg,
          completer: completer,
        );
      }

      // ✅ 按 type 分派到对应SDK方法
      // 判断是否为群聊消息（通过chatId判断或chatType字段）
      final isGroupMsg =
          messageToSend.chatId.isNotEmpty &&
          ChatIdUtils.isGroupChat(messageToSend.chatId);

      switch (messageToSend.type) {
        // ---- 文本消息 (1) ----
        case 1:
          // 构造 ReplyInfo（如果有引用回复）
          ReplyInfo? replyInfo;
          if (messageToSend.replyToMsgId != null &&
              messageToSend.replyToMsgId!.isNotEmpty) {
            replyInfo = ReplyInfo(
              replyToMsgId: ProtoConverterUtil.snowflakeStringToInt64(
                messageToSend.replyToMsgId!,
              ),
              replyToUserId: messageToSend.replyToUser != null
                  ? ProtoConverterUtil.snowflakeStringToInt64(
                      messageToSend.replyToUser!,
                    )
                  : Int64.ZERO,
              replyToContent: messageToSend.replyToContent ?? '',
              replyToFormat: 1,
            );
          }
          if (isGroupMsg) {
            await _imClient.sendGroupTextMessage(
              messageToSend.toUserId,
              messageToSend.content,
              replyInfo: replyInfo,
              callback: callback,
            );
          } else {
            await _imClient.sendTextMessage(
              messageToSend.toUserId,
              messageToSend.content,
              replyInfo: replyInfo,
              clientMsgId: messageToSend.clientMsgId,
              timestamp: messageToSend.timestamp,
              callback: callback,
            );
          }
          break;

        // ---- 语音消息 (2) ----
        case 2:
          final jsonData =
              json.decode(messageToSend.content) as Map<String, dynamic>;
          if (isGroupMsg) {
            await _imClient.sendGroupMediaMessage(
              messageToSend.toUserId,
              jsonData['filePath'] as String? ?? '',
              XZLLMessageType.voice,
              duration: jsonData['duration'] as int? ?? 0,
              callback: callback,
            );
          } else {
            await _imClient.sendVoiceMessage(
              messageToSend.toUserId,
              jsonData['filePath'] as String? ?? '',
              duration: jsonData['duration'] as int? ?? 0,
              clientMsgId: messageToSend.clientMsgId,
              timestamp: messageToSend.timestamp,
              callback: callback,
            );
          }
          break;

        // ---- 位置消息 (3) ----
        case 3:
          final jsonData =
              json.decode(messageToSend.content) as Map<String, dynamic>;
          if (isGroupMsg) {
            await _imClient.sendGroupMediaMessage(
              messageToSend.toUserId,
              jsonEncode({
                'lat': (jsonData['lat'] as num?)?.toDouble() ?? 0.0,
                'lng': (jsonData['lng'] as num?)?.toDouble() ?? 0.0,
                'address': jsonData['address'] as String? ?? '',
              }),
              XZLLMessageType.location,
              callback: callback,
            );
          } else {
            await _imClient.sendLocationMessage(
              messageToSend.toUserId,
              latitude: (jsonData['lat'] as num?)?.toDouble() ?? 0.0,
              longitude: (jsonData['lng'] as num?)?.toDouble() ?? 0.0,
              address: jsonData['address'] as String? ?? '',
              callback: callback,
            );
          }
          break;

        // ---- 图片消息 (4) ----
        case 4:
          final jsonData = _safeParseJson(messageToSend.content);
          final imagePath =
              jsonData?['filePath'] as String? ?? messageToSend.content;
          final imageQuality = _parseMediaQuality(
            jsonData?['quality'] as String?,
          );
          final processedImage = await _mediaPreprocessService.prepareImage(
            imagePath,
            quality: imageQuality,
          );
          if (isGroupMsg) {
            await _imClient.sendGroupMediaMessage(
              messageToSend.toUserId,
              processedImage.uploadPath,
              XZLLMessageType.image,
              callback:
                  (success, {clientMsgId, serverMsgId, content, errorMsg}) {
                    callback(
                      success,
                      clientMsgId: clientMsgId,
                      serverMsgId: serverMsgId,
                      content: _decorateImageContent(content, processedImage),
                      errorMsg: errorMsg,
                    );
                  },
            );
          } else {
            await _imClient.sendImageMessage(
              messageToSend.toUserId,
              processedImage.uploadPath,
              clientMsgId: messageToSend.clientMsgId,
              timestamp: messageToSend.timestamp,
              callback:
                  (success, {clientMsgId, serverMsgId, content, errorMsg}) {
                    callback(
                      success,
                      clientMsgId: clientMsgId,
                      serverMsgId: serverMsgId,
                      content: _decorateImageContent(content, processedImage),
                      errorMsg: errorMsg,
                    );
                  },
            );
          }
          break;

        // ---- 视频消息 (5) ----
        case 5:
          final jsonData =
              json.decode(messageToSend.content) as Map<String, dynamic>;
          final videoQuality = _parseMediaQuality(
            jsonData['quality'] as String?,
          );
          final processedVideo = await _mediaPreprocessService.prepareVideo(
            jsonData['filePath'] as String? ?? '',
            quality: videoQuality,
            thumbnailPath: jsonData['thumbnailPath'] as String?,
            duration: jsonData['duration'] as int? ?? 0,
          );
          if (isGroupMsg) {
            await _imClient.sendGroupMediaMessage(
              messageToSend.toUserId,
              processedVideo.uploadPath,
              XZLLMessageType.video,
              duration: processedVideo.duration,
              thumbnailPath: processedVideo.thumbnailPath,
              callback:
                  (success, {clientMsgId, serverMsgId, content, errorMsg}) {
                    callback(
                      success,
                      clientMsgId: clientMsgId,
                      serverMsgId: serverMsgId,
                      content: _decorateVideoContent(content, processedVideo),
                      errorMsg: errorMsg,
                    );
                  },
            );
          } else {
            await _imClient.sendVideoMessage(
              messageToSend.toUserId,
              processedVideo.uploadPath,
              duration: processedVideo.duration,
              thumbnailPath: processedVideo.thumbnailPath,
              clientMsgId: messageToSend.clientMsgId,
              timestamp: messageToSend.timestamp,
              callback:
                  (success, {clientMsgId, serverMsgId, content, errorMsg}) {
                    callback(
                      success,
                      clientMsgId: clientMsgId,
                      serverMsgId: serverMsgId,
                      content: _decorateVideoContent(content, processedVideo),
                      errorMsg: errorMsg,
                    );
                  },
            );
          }
          break;

        // ---- 文件消息 (6) ----
        case 6:
          if (isGroupMsg) {
            await _imClient.sendGroupMediaMessage(
              messageToSend.toUserId,
              messageToSend.content,
              XZLLMessageType.file,
              callback: callback,
            );
          } else {
            await _imClient.sendFileMessage(
              messageToSend.toUserId,
              messageToSend.content,
              clientMsgId: messageToSend.clientMsgId,
              timestamp: messageToSend.timestamp,
              callback: callback,
            );
          }
          break;

        // ---- 表情消息 (7) ----
        case 7:
          final jsonData = json.decode(message.content) as Map<String, dynamic>;
          if (isGroupMsg) {
            await _imClient.sendGroupTextMessage(
              message.toUserId,
              message.content, // 表情消息以文本形式发送
              callback: callback,
            );
          } else {
            await _imClient.sendEmojiMessage(
              message.toUserId,
              emojiCode: jsonData['emojiCode'] as String? ?? '',
              emojiName: jsonData['emojiName'] as String? ?? '',
              emojiUrl: jsonData['emojiUrl'] as String? ?? '',
              callback: callback,
            );
          }
          break;

        // ---- 链接消息 (8) ----
        case 8:
          final jsonData = json.decode(message.content) as Map<String, dynamic>;
          if (isGroupMsg) {
            await _imClient.sendGroupTextMessage(
              message.toUserId,
              message.content, // 链接消息以文本形式发送
              callback: callback,
            );
          } else {
            await _imClient.sendLinkMessage(
              message.toUserId,
              url: jsonData['url'] as String? ?? '',
              title: jsonData['title'] as String? ?? '',
              desc: jsonData['desc'] as String? ?? '',
              imageUrl: jsonData['imageUrl'] as String? ?? '',
              callback: callback,
            );
          }
          break;

        default:
          errorDetailed(
            '❌ 不支持的消息类型: ${message.type}',
            tag: 'im',
            fields: {'type': message.type},
          );
          completer.complete(null);
      }

      return await completer.future;
    } catch (e, s) {
      errorDetailed(
        '❌ 发送消息异常: type=${message.type}, error=$e',
        stackTrace: s,
        tag: 'im',
        fields: {
          'chatId': message.chatId,
          'clientMsgId': message.clientMsgId,
          'type': message.type,
        },
      );
      return null;
    }
  }

  /// Fix 2+4: 重试发送失败的消息（跳过已上传的媒体，仅重发 WS）
  ///
  /// 通过 SDK 的 resendMessage 直接从 DB 读取消息并通过 WS 重发，
  /// 媒体消息不会重复上传。
  Future<ChatMessage?> retryMessage(String clientMsgId) async {
    try {
      final completer = Completer<ChatMessage?>();

      await _imClient.resendMessage(
        clientMsgId,
        callback: (success, {clientMsgId, serverMsgId, content, errorMsg}) {
          if (success) {
            info(
              '✅ 消息重发成功: clientMsgId=$clientMsgId',
              tag: 'im',
              fields: {'clientMsgId': clientMsgId},
            );
            final isGroupMsg = ChatIdUtils.isGroupChat('');

            completer.complete(
              ChatMessage(
                clientMsgId: clientMsgId ?? '',
                msgId: serverMsgId ?? '',
                content: content ?? '',
                fromUserId: _appData.user.value.id,
                toUserId: '',
                type: 0,
                status: isGroupMsg
                    ? MessageStatus.serverReceived
                    : MessageStatus.sending,
                timestamp: DateTime.now(),
                chatId: '',
              ),
            );
          } else {
            errorDetailed(
              '❌ 消息重发失败: $errorMsg',
              tag: 'im',
              fields: {'clientMsgId': clientMsgId},
            );
            completer.complete(null);
          }
        },
      );

      return completer.future;
    } catch (e, s) {
      errorDetailed(
        '❌ 重试消息异常: $e',
        stackTrace: s,
        tag: 'im',
        fields: {'clientMsgId': clientMsgId},
      );
      return null;
    }
  }

  /// @Deprecated 已弃用。已读由 READ_RECEIPT 水位线机制统一处理
  @Deprecated('Use sendReadReceipt instead')
  void sendReadAck(
    String clientMsgId,
    String serverMsgId,
    String fromUserId,
    String toUserId,
  ) {
    // no-op: 已读由 READ_RECEIPT 水位线机制处理
  }

  /// @Deprecated 已弃用。群聊已读由 READ_RECEIPT 水位线机制统一处理
  @Deprecated('Use sendReadReceipt with chatType=2 instead')
  void sendGroupReadAck(String chatId, String msgId) {
    // no-op: 已读由 READ_RECEIPT 水位线机制处理
  }

  /// 撤回消息
  void withdrawMessage(String msgId, String fromUserId, String toUserId) {
    if (!_imClient.isConnected) {
      error('未连接到IM服务器，无法撤回消息');
      return;
    }

    info('🗑️ 撤回消息: $msgId');
    _imClient.withdrawMessage(msgId, fromUserId, toUserId);
  }

  /// 撤回群聊消息（走 GROUP_WITHDRAW）
  void withdrawGroupMessage(String chatId, String msgId) {
    if (!_imClient.isConnected) {
      error('未连接到IM服务器，无法撤回群聊消息');
      return;
    }

    info('🗑️ 撤回群聊消息: chatId=$chatId, msgId=$msgId');
    _imClient.withdrawGroupMessage(chatId, msgId);
  }

  // ==================== 会话和消息查询 ====================

  /// 获取所有会话
  ///
  /// 返回会话列表，包含最后一条消息、未读数等信息
  Future<List<Map<String, dynamic>>> getConversations() async {
    try {
      return await _imClient.getConversations();
    } catch (e, s) {
      error('❌ 获取会话列表失败: $e', s);
      return [];
    }
  }

  /// 获取与指定用户的消息记录
  ///
  /// [targetUserId] 目标用户ID
  /// [limit] 每次加载的消息数量，默认50条
  /// [offset] 偏移量，用于分页加载
  Future<List<ChatMessage>> getMessages(
    String targetUserId, {
    int limit = 50,
    int offset = 0,
  }) async {
    try {
      final sdkMessages = await _imClient.getMessages(
        targetUserId,
        limit: limit,
        offset: offset,
      );

      return sdkMessages.map(_toChatMessage).toList();
    } catch (e, s) {
      error('❌ 获取消息记录失败: $e', s);
      return [];
    }
  }

  MediaSendQuality _parseMediaQuality(String? quality) {
    return quality == MediaSendQuality.original.value
        ? MediaSendQuality.original
        : MediaSendQuality.compressed;
  }

  Map<String, dynamic>? _safeParseJson(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final parsed = json.decode(raw);
      return parsed is Map<String, dynamic> ? parsed : null;
    } catch (_) {
      debug('解析消息扩展字段 JSON 失败');
      return null;
    }
  }

  String _decorateImageContent(String? rawContent, ProcessedImageResult image) {
    final content = _safeParseJson(rawContent) ?? {};
    content['width'] = image.width;
    content['height'] = image.height;
    content['size'] = image.size;
    content['quality'] = image.quality.value;
    // 写入本地缩略图路径，发送方气泡可立即用 Image.file 渲染
    if (image.localPreviewPath != null && image.localPreviewPath!.isNotEmpty) {
      content['localThumbnailPath'] = image.localPreviewPath;
    }
    return json.encode(content);
  }

  String _decorateVideoContent(String? rawContent, ProcessedVideoResult video) {
    final content = _safeParseJson(rawContent) ?? {};
    content['width'] = video.width;
    content['height'] = video.height;
    content['size'] = video.size;
    content['duration'] = video.duration;
    content['quality'] = video.quality.value;
    // 保留本地缩略图路径，发送端即时显示
    if (video.thumbnailPath != null && video.thumbnailPath!.isNotEmpty) {
      content['localThumbnailPath'] = video.thumbnailPath;
    }
    return json.encode(content);
  }

  ChatMessage _toChatMessage(XZLLIMMessage sdkMsg) {
    return ChatMessage(
      clientMsgId: sdkMsg.clientMsgId,
      msgId: sdkMsg.msgId,
      fromUserId: sdkMsg.fromUserId,
      toUserId: sdkMsg.toUserId,
      content: sdkMsg.content,
      type: sdkMsg.type,
      timestamp: sdkMsg.timestamp,
      status: _convertMessageStatus(sdkMsg.status),
      chatId: sdkMsg.chatId,
      replyToMsgId: sdkMsg.replyToMsgId,
      replyToContent: sdkMsg.replyToContent,
      replyToUser: sdkMsg.replyToNickname ?? sdkMsg.replyToUserId,
      readCount: sdkMsg.readCount,
      fromNickname: sdkMsg.fromNickname,
      fromAvatar: sdkMsg.fromAvatar,
    );
  }

  /// 按chatId获取本地消息，避免targetUserId缺失时无法加载。
  Future<List<ChatMessage>> getMessagesByChatId(
    String chatId, {
    int limit = 50,
    int offset = 0,
  }) async {
    try {
      info(
        '[IMSDK] 📋 getMessagesByChatId: chatId=$chatId, limit=$limit, offset=$offset',
      );
      final sdkMessages = await _imClient.getMessagesByChatId(
        chatId,
        limit: limit,
        offset: offset,
      );
      final result = sdkMessages.map(_toChatMessage).toList();
      info(
        '[IMSDK] 📋 getMessagesByChatId 返回 ${result.length} 条 (SDK原始=${sdkMessages.length})',
      );
      for (int i = 0; i < result.length; i++) {
        final m = result[i];
        info(
          '[IMSDK]   [$i] clientMsgId=${m.clientMsgId}, msgId=${m.msgId}, type=${m.type}, status=${m.status.desc}, fromUserId=${m.fromUserId}',
        );
      }
      return result;
    } catch (e, s) {
      error('[IMSDK] ❌ 根据chatId获取消息记录失败: $e', s);
      return [];
    }
  }

  /// 根据会话ID获取最新的本地消息（时间倒序，用于断网补齐）
  Future<List<ChatMessage>> getLatestMessagesByChatId(
    String chatId, {
    int limit = 50,
  }) async {
    try {
      info(
        '[IMSDK] 📋 getLatestMessagesByChatId: chatId=$chatId, limit=$limit',
      );
      final sdkMessages = await _imClient.getLatestMessagesByChatId(
        chatId,
        limit: limit,
      );
      final result = sdkMessages.map(_toChatMessage).toList();
      info('[IMSDK] 📋 getLatestMessagesByChatId 返回 ${result.length} 条');
      return result;
    } catch (e, s) {
      error('[IMSDK] ❌ 获取最新本地消息失败: $e', s);
      return [];
    }
  }

  /// 更新会话未读数
  ///
  /// [chatId] 会话ID
  /// [unreadCount] 未读消息数
  Future<void> updateConversationUnreadCount(
    String chatId,
    int unreadCount,
  ) async {
    try {
      await _imClient.updateConversationUnreadCount(chatId, unreadCount);
    } catch (e, s) {
      error('❌ 更新会话未读数失败: $e', s);
    }
  }

  /// CH7W-069：清除 [有人@我] 标记（进入会话加载完成/长按标已读时调用）
  Future<void> clearAtMeFlag(String chatId) async {
    try {
      await _imClient.clearAtMeFlag(chatId);
    } catch (e, s) {
      error('❌ 清除 [有人@我] 标记失败: $e', s);
    }
  }

  /// 清空指定会话的本地聊天记录（走查 7 轮：仅清自己视角）。
  /// 转发 SDK clearChatHistory：删本地 messages + 重置会话摘要。
  Future<bool> clearChatHistory(String chatId) async {
    try {
      return await _imClient.clearChatHistory(chatId);
    } catch (e, s) {
      error('❌ 清空会话本地记录失败: $e', s);
      return false;
    }
  }

  /// 更新消息状态（写入 SDK 本地数据库）
  Future<void> updateMessageStatus(String clientMsgId, int status) async {
    try {
      await _imClient.updateMessageStatus(clientMsgId, status);
    } catch (e, s) {
      error('❌ 更新消息状态失败: $e', s);
    }
  }

  /// 清空当前用户的所有数据
  ///
  /// 用于用户退出登录时清理本地数据
  Future<void> clearUserData() async {
    try {
      await _imClient.clearUserData();
      info('🗑️ 用户数据已清空');
    } catch (e, s) {
      error('❌ 清空用户数据失败: $e', s);
    }
  }

  // ==================== 好友管理 ====================

  /// 获取好友列表
  Future<List<Map<String, dynamic>>> getFriendList() async {
    try {
      final friends = await _imClient.getFriendList();
      info('👥 获取到 ${friends.length} 个好友');
      return friends
          .map(
            (user) => {
              'userId': user.id,
              'username': user.username,
              'nickname': user.nickname,
              'avatar': user.avatar ?? '',
            },
          )
          .toList();
    } catch (e, s) {
      error('❌ 获取好友列表失败: $e', s);
      return [];
    }
  }

  /// 搜索用户
  Future<List<Map<String, dynamic>>> searchUser(String keyword) async {
    try {
      final users = await _imClient.searchUser(keyword);
      info('🔍 搜索到 ${users.length} 个用户');
      return users
          .map(
            (user) => {
              'userId': user.id,
              'username': user.username,
              'nickname': user.nickname,
              'avatar': user.avatar ?? '',
            },
          )
          .toList();
    } catch (e, s) {
      error('❌ 搜索用户失败: $e', s);
      return [];
    }
  }

  /// 发送好友请求
  Future<bool> sendFriendRequest(String toUserId, String requestMessage) async {
    try {
      final result = await _imClient.sendFriendRequest(
        toUserId,
        requestMessage,
      );
      if (result) {
        info('✅ 好友请求已发送');
      } else {
        error('❌ 好友请求发送失败');
      }
      return result;
    } catch (e, s) {
      error('❌ 发送好友请求异常: $e', s);
      return false;
    }
  }

  /// 获取好友请求列表
  Future<List<Map<String, dynamic>>> getFriendRequestList() async {
    try {
      final requests = await _imClient.getFriendRequestList();
      info('📬 获取到 ${requests.length} 个好友请求');
      return requests;
    } catch (e, s) {
      error('❌ 获取好友请求列表失败: $e', s);
      return [];
    }
  }

  /// 处理好友请求
  Future<bool> handleFriendRequest(String requestId, bool accept) async {
    try {
      final result = await _imClient.handleFriendRequest(requestId, accept);
      if (result) {
        info('✅ 好友请求已处理');
      } else {
        error('❌ 处理好友请求失败');
      }
      return result;
    } catch (e, s) {
      error('❌ 处理好友请求异常: $e', s);
      return false;
    }
  }

  /// 删除好友
  Future<bool> deleteFriend(String friendUserId) async {
    try {
      final result = await _imClient.deleteFriend(friendUserId);
      if (result) {
        info('✅ 好友已删除');
      } else {
        error('❌ 删除好友失败');
      }
      return result;
    } catch (e, s) {
      error('❌ 删除好友异常: $e', s);
      return false;
    }
  }

  /// 从服务器拉取消息历史（离线消息）
  Future<List<ChatMessage>> fetchMessagesFromServer(
    String targetUserId, {
    int limit = 50,
  }) async {
    try {
      final sdkMessages = await _imClient.fetchMessagesFromServer(
        targetUserId,
        limit: limit,
      );

      return sdkMessages.map(_toChatMessage).toList();
    } catch (e, s) {
      error('❌ 拉取消息失败: $e', s);
      return [];
    }
  }

  /// 从服务端拉取C2C历史并落入SDK本地库。
  Future<List<ChatMessage>> fetchC2CHistory({
    required String chatId,
    String? lastMsgId,
    int pageSize = 50,
    bool reverse = true,
    bool includeAnchor = false,
  }) async {
    try {
      info(
        '[IMSDK] 🌐 fetchC2CHistory: chatId=$chatId, lastMsgId=$lastMsgId, pageSize=$pageSize, reverse=$reverse, includeAnchor=$includeAnchor',
      );
      final sdkMessages = await _imClient.fetchC2CHistory(
        chatId: chatId,
        lastMsgId: lastMsgId,
        pageSize: pageSize,
        reverse: reverse,
        includeAnchor: includeAnchor,
      );
      final result = sdkMessages.map(_toChatMessage).toList();
      info('[IMSDK] 🌐 fetchC2CHistory 返回 ${result.length} 条');
      for (int i = 0; i < result.length; i++) {
        final m = result[i];
        info(
          '[IMSDK]   [$i] clientMsgId=${m.clientMsgId}, msgId=${m.msgId}, type=${m.type}, status=${m.status.desc}, fromUserId=${m.fromUserId}',
        );
      }
      return result;
    } catch (e, s) {
      errorDetailed(
        '[IMSDK] ❌ 拉取C2C历史失败: $e',
        stackTrace: s,
        tag: 'im',
        fields: {'chatId': chatId, 'pageSize': pageSize},
      );
      warning(
        '[IMSDK] C2C历史拉取失败（调用方将视为空）: chatId=$chatId',
        tag: 'im',
        fields: {'chatId': chatId, 'pageSize': pageSize},
      );
      return [];
    }
  }

  Future<List<ChatMessage>> fetchGroupHistory({
    required String chatId,
    String? lastMsgId,
    int pageSize = 50,
    bool reverse = true,
    bool includeAnchor = false,
  }) async {
    try {
      final sdkMessages = await _imClient.fetchGroupHistory(
        chatId: chatId,
        lastMsgId: lastMsgId,
        pageSize: pageSize,
        reverse: reverse,
        includeAnchor: includeAnchor,
      );
      return sdkMessages.map(_toChatMessage).toList();
    } catch (e, s) {
      errorDetailed(
        '❌ 拉取群聊历史失败: $e',
        stackTrace: s,
        tag: 'im',
        fields: {'chatId': chatId, 'pageSize': pageSize},
      );
      warning(
        '❌ 群聊历史拉取失败（调用方将视为空）: chatId=$chatId',
        tag: 'im',
        fields: {'chatId': chatId, 'pageSize': pageSize},
      );
      return [];
    }
  }

  /// 拉取群消息已读/未读详情（feat-group-read-count）
  Future<Map<String, dynamic>?> fetchGroupReadDetail({
    required String chatId,
    required String msgId,
  }) async {
    try {
      return await _imClient.fetchGroupReadDetail(chatId: chatId, msgId: msgId);
    } catch (e, s) {
      errorDetailed(
        '❌ 拉取群消息已读详情失败: $e',
        stackTrace: s,
        tag: 'im',
        fields: {'chatId': chatId, 'msgId': msgId},
      );
      return null;
    }
  }

  /// 群已读增量查询（feat-group-read-count-refresh）：按 msgId 区间取最新 readCount。
  Future<List<Map<String, dynamic>>> fetchGroupReadCounts({
    required String chatId,
    required String fromMsgId,
    required String toMsgId,
  }) async {
    try {
      return await _imClient.fetchGroupReadCounts(
        chatId: chatId,
        fromMsgId: fromMsgId,
        toMsgId: toMsgId,
      );
    } catch (e) {
      error('[IMSDK] ❌ 拉取群已读增量失败: $e');
      return [];
    }
  }

  /// 群已读人数快照落库（进群对齐后持久化，重进会话直接展示，不闪烁）。
  Future<void> persistMessageReadCount(ChatMessage message) async {
    final msgId = message.msgId;
    final readCount = message.readCount;
    if (msgId.isEmpty || readCount == null || message.chatId.isEmpty) return;
    try {
      await _imClient.updateMessageReadCount(message.chatId, msgId, readCount);
    } catch (e) {
      error('[IMSDK] ❌ 群已读人数落库失败: $e');
    }
  }

  /// 群成员本地缓存：进群首帧直接渲染缓存头像/昵称，后台 HTTP 刷新。
  Future<List<Map<String, dynamic>>> getCachedGroupMembers(
    String groupId,
  ) async {
    try {
      return await _imClient.getCachedGroupMembers(groupId);
    } catch (e) {
      error('[IMSDK] ❌ 读群成员缓存失败: $e');
      return [];
    }
  }

  Future<void> saveGroupMembers(
    String groupId,
    List<Map<String, dynamic>> members,
  ) async {
    try {
      await _imClient.saveGroupMembers(groupId, members);
    } catch (e) {
      error('[IMSDK] ❌ 写群成员缓存失败: $e');
    }
  }

  /// 跨设备同步：先拉服务端会话列表，再并发拉取历史消息到本地。
  ///
  /// 优化点：
  /// - 并发拉取（最多5个并发），避免串行等待
  /// - 递归续拉：返回条数==pageSize时继续拉下一页（最多3页）
  /// - maxConversations 默认50，覆盖更多会话
  /// 跨设备历史同步
  /// [pageSize] 每个会话拉取消息的分页大小
  /// [maxConversations] 最大同步会话数，0表示全量同步（递归拉取所有分页）
  /// [concurrency] 并发拉取消息的会话数
  /// 读取**本地会话库**（PP-139）。
  ///
  /// SDK 早有公开方法 `XZLLIMClient.getConversations()`（读 `conversations` 表，
  /// 见 `xzll_database_manager.dart:1127`），但客户端此前**从未调用** ——
  /// 会话列表首屏唯一数据源是服务端 `lastChatList`，接口一挂（如一次后端重启）
  /// 用户就完全看不到历史会话。本方法把它透出给会话列表做首屏渲染。
  ///
  /// 只做本地读，不发网络；失败返回空列表（首屏退化为原来的纯网络路径）。
  Future<List<Conversation>> getLocalConversations() async {
    try {
      final rows = await _imClient.getConversations();
      final uid = _appData.user.value.id;
      final list = <Conversation>[];
      for (final row in rows) {
        final conv = localRowToConversation(row, currentUserId: uid);
        if (conv != null) list.add(conv);
      }
      info('💾 本地会话库读取 ${list.length} 个会话（首屏兜底）');
      return list;
    } catch (e) {
      warning('⚠️ 读取本地会话失败，首屏退化为纯网络加载: $e');
      return const [];
    }
  }

  /// 会话展示信息（昵称/头像）批量落盘（走查反馈：冷启动首帧完整形态）。
  Future<void> updateConversationDisplayInfo(
    List<Map<String, String>> items,
  ) async {
    try {
      final uid = _appData.user.value.id;
      await _imClient.updateConversationDisplayInfo(uid, items);
    } catch (e) {
      warning('⚠️ 落盘会话展示信息失败（不影响列表）: $e');
    }
  }

  Future<void> syncCrossDeviceHistory({
    int pageSize = 50,
    int maxConversations = 0,
    int concurrency = 5,
  }) async {
    if (_isSyncingCrossDeviceHistory) {
      info('🔄 跨设备历史同步进行中，跳过重复触发');
      return;
    }

    _isSyncingCrossDeviceHistory = true;
    try {
      info('🌐 开始跨设备历史同步...');

      // 全量拉取会话列表（递归分页）
      final conversations = await _fetchAllConversations(
        pageSize: 50,
        maxConversations: maxConversations,
      );

      if (conversations.isEmpty) {
        info('💭 没有可同步的服务端会话');
        return;
      }

      final currentUserId = _appData.user.value.id;

      // ✅ 先同步会话元数据到本地（串行，轻量）
      for (final conversation in conversations) {
        final chatId = conversation.chatId;
        if (chatId == null || chatId.isEmpty) continue;

        final isGroup =
            conversation.chatType == ChatIdUtils.chatTypeGroup ||
            ChatIdUtils.isGroupChat(chatId);

        await _imClient.syncConversationToLocal(
          targetUserId: isGroup
              ? (conversation.targetUserId ?? currentUserId)
              : (conversation.targetUserId ?? ''),
          chatId: chatId,
          lastMessage: conversation.lastMessage,
          lastMsgId: conversation.lastMsgId,
          lastMsgTime: conversation.lastMsgTime,
          lastMsgFormat: conversation.lastMsgFormat ?? 1,
          unreadCount: conversation.unreadCount,
          chatType:
              conversation.chatType ??
              (isGroup ? ChatIdUtils.chatTypeGroup : ChatIdUtils.chatTypeC2C),
          groupId: conversation.groupId,
          groupName: conversation.groupName,
        );
      }

      // ✅ 并发拉取历史消息（根据 concurrency 参数控制并发度）
      final tasks = <Future<void>>[];

      for (final conversation in conversations) {
        final chatId = conversation.chatId;
        if (chatId == null || chatId.isEmpty) continue;

        final isGroup =
            conversation.chatType == ChatIdUtils.chatTypeGroup ||
            ChatIdUtils.isGroupChat(chatId);

        tasks.add(_syncConversationMessages(chatId, isGroup, pageSize));

        // 控制并发度：每满concurrency个等待一批
        if (tasks.length >= concurrency) {
          await Future.wait(tasks);
          tasks.clear();
        }
      }
      // 处理剩余任务
      if (tasks.isNotEmpty) {
        await Future.wait(tasks);
      }

      info('✅ 跨设备历史同步完成: ${conversations.length} 个会话');
    } catch (e, s) {
      error('❌ 跨设备历史同步失败: $e', s);
    } finally {
      _isSyncingCrossDeviceHistory = false;
    }
  }

  /// 递归分页拉取所有会话列表
  /// [maxConversations] 为0表示全量拉取，否则为最大数量上限
  Future<List<Conversation>> _fetchAllConversations({
    int pageSize = 50,
    int maxConversations = 0,
  }) async {
    final allConversations = <Conversation>[];
    int currentPage = 1;
    const int maxPages = 20; // 安全上限，防止无限循环

    while (currentPage <= maxPages) {
      final response = await ConversationService().getConversationList(
        currentPage: currentPage,
        pageSize: pageSize,
      );

      if (!response.success ||
          response.data == null ||
          response.data!.isEmpty) {
        break;
      }

      allConversations.addAll(response.data!);

      // 达到上限则截断
      if (maxConversations > 0 && allConversations.length >= maxConversations) {
        break;
      }

      // 未填满一页说明没有更多数据
      if (response.data!.length < pageSize) {
        break;
      }

      currentPage++;
    }

    // 如果有上限则截取
    if (maxConversations > 0 && allConversations.length > maxConversations) {
      return allConversations.sublist(0, maxConversations);
    }
    return allConversations;
  }

  /// 单个会话的消息拉取（支持递归续拉，最多3页）
  Future<void> _syncConversationMessages(
    String chatId,
    bool isGroup,
    int pageSize,
  ) async {
    const int maxPages = 3;
    String? lastMsgId;

    for (int page = 0; page < maxPages; page++) {
      try {
        final messages = isGroup
            ? await fetchGroupHistory(
                chatId: chatId,
                pageSize: pageSize,
                lastMsgId: lastMsgId,
                reverse: false,
              )
            : await fetchC2CHistory(
                chatId: chatId,
                pageSize: pageSize,
                lastMsgId: lastMsgId,
                reverse: false,
              );

        if (messages.isEmpty) break;

        // 如果返回条数 < pageSize，说明没有更多数据
        if (messages.length < pageSize) break;

        // 取最后一条的msgId作为下一页游标
        lastMsgId = messages.last.msgId;
        if (lastMsgId.isEmpty) break;

        info('🔄 续拉第${page + 2}页: chatId=$chatId, lastMsgId=$lastMsgId');
      } catch (e, s) {
        error('❌ 续拉失败: chatId=$chatId, page=$page, error=$e', s);
        break;
      }
    }
  }

  /// 设置应用是否在后台
  void setAppInBackground(bool inBackground) {
    _isAppInBackground = inBackground;
    info('📱 应用${inBackground ? "进入后台" : "回到前台"}');
  }

  /// 处理连接状态变化
  void _handleConnectionStatusChange(XZLLConnectionStatus status) {
    WebSocketStatus? wsStatus;

    switch (status) {
      case XZLLConnectionStatus.disconnected:
        wsStatus = WebSocketStatus.disconnected;
        break;
      case XZLLConnectionStatus.connecting:
        wsStatus = WebSocketStatus.connecting;
        break;
      case XZLLConnectionStatus.connected:
        wsStatus = WebSocketStatus.connected;
        break;
      case XZLLConnectionStatus.reconnecting:
        wsStatus = WebSocketStatus.reconnecting;
        break;
    }

    if (wsStatus != null) {
      AppEvent.webSocketStatus.add(wsStatus);
      info('🔄 连接状态更新: ${wsStatus.name}');

      // ✅ 重连成功后自动同步离线消息（解决群聊离线消息不显示的问题）
      // 首次连接不触发（由 ConversationLogic.loadConversations 触发）
      if (wsStatus == WebSocketStatus.connected) {
        if (_hasConnectedOnce) {
          _syncAfterReconnect();
        } else {
          _hasConnectedOnce = true;
        }
      }
    }
  }

  /// 重连成功后同步离线消息
  Future<void> _syncAfterReconnect() async {
    try {
      info('🔄 重连成功，开始同步离线消息...');
      // 刷新Badge
      _refreshBadgeOnConnected();
      // 同步跞设备历史（拉取所有会话的最新消息，包括群聊）
      await syncCrossDeviceHistory();
      // 通知当前打开的聊天页重载消息
      final currentChatId = AppEvent.currentOpenChatId.value;
      if (currentChatId.isNotEmpty) {
        AppEvent.onOfflineSyncComplete.add(currentChatId);
      }
      info('✅ 离线消息同步完成');
    } catch (e, s) {
      error('❌ 重连后同步失败: $e', s);
    }
  }

  /// 离线消息同步完成回调：通知会话列表重新加载，重载当前聊天页消息
  void _onOfflineSyncComplete() {
    info('🔄 离线消息同步完成，触发UI刷新');
    // 通知 ConversationLogic 刷新会话列表（而不是用空列表覆盖）
    // PP-141：改走带判定的入口——冷启动刚加载过时不再冗余全量重载
    if (Get.isRegistered<ConversationLogic>()) {
      Get.find<ConversationLogic>().onOfflineSyncComplete();
    }
    // 走查12项#11/12实锤：离线同步把未读写进 SDK DB 后从不广播角标事件，
    // 且 PP-141 五秒窗口内会跳过重载——总未读角标停在旧值不增长。补广播
    // （若随后重载完成，loadConversations 内的广播会再校准一次，幂等）。
    AppEvent.onConversationListChanged.add(null);
    // 如果用户正在聊天页，通知重载消息
    final currentChatId = AppEvent.currentOpenChatId.value;
    if (currentChatId.isNotEmpty) {
      AppEvent.onOfflineSyncComplete.add(currentChatId);
    }
  }

  /// 处理接收到的消息
  void _onMessageReceived(XZLLIMMessage sdkMessage) {
    try {
      info('📨 收到SDK消息: ${sdkMessage.content}');

      // 转换为ChatMessage
      final chatMessage = ChatMessage(
        clientMsgId: sdkMessage.clientMsgId,
        msgId: sdkMessage.msgId,
        fromUserId: sdkMessage.fromUserId,
        toUserId: sdkMessage.toUserId,
        content: sdkMessage.content,
        type: sdkMessage.type,
        timestamp: sdkMessage.timestamp,
        status: _convertMessageStatus(sdkMessage.status),
        chatId: sdkMessage.chatId,
        replyToMsgId: sdkMessage.replyToMsgId,
        replyToContent: sdkMessage.replyToContent,
        replyToUser: sdkMessage.replyToNickname ?? sdkMessage.replyToUserId,
        mentionedUserIds: sdkMessage.mentionedUserIds, // CH7W-069：透传@列表
      );

      // 触发消息接收事件
      AppEvent.onMessageReceived.add(chatMessage);

      // 群系统消息（msgFormat=9）：通知会话列表刷新（群名/公告/全员禁言等变更）
      if (chatMessage.type == MessageType.system.code &&
          ChatIdUtils.isGroupChat(chatMessage.chatId)) {
        AppEvent.onGroupSystemMessage.add(null);
      }

      // 更新会话列表
      _updateConversationOnNewMessage(chatMessage);

      // 更新Badge（角标未读数）
      _updateBadgeOnNewMessage(chatMessage);
    } catch (e, s) {
      error('❌ 处理接收消息失败: $e', s);
    }
  }

  /// 处理消息状态变化
  ///
  /// [code] 可选业务码：透传服务端 ImProtoResponse.code（仅群发失败链路带值，
  /// 如 -5=MUTED 被禁言），供客户端精准提示。向后兼容：旧链路/非群发为 null。
  void _onMessageStatusChanged(
    String messageId,
    int status,
    String? serverMsgId, [
    int? code,
  ]) {
    try {
      info('✓ 消息状态变化: $messageId -> $status, code=$code');

      // 转换状态
      MessageStatus messageStatus;
      if (status == -1) {
        messageStatus = MessageStatus.fail;
      } else if (status == 1) {
        messageStatus = MessageStatus.serverReceived;
      } else if (status == 4) {
        messageStatus = MessageStatus.readed;
      } else if (status == 5) {
        messageStatus = MessageStatus.withdraw;
      } else if (status == 3) {
        // 状态3是接收方设备已收到但未读的ACK（接收方发送的未读回执）
        // 对发送方而言，这表示消息已送达对方设备，应保持单勾（已送达），
        // 不应显示为双勾（未读），待接收方真正已读后由状态4更新
        messageStatus = MessageStatus.serverReceived;
      } else if (status == 0) {
        messageStatus = MessageStatus.sending;
      } else {
        messageStatus = MessageStatus.unRead;
      }

      // 触发状态变化事件
      AppEvent.onMessageStatusChanged.add(
        MessageStatusChangedModel(
          messageId: messageId,
          messageStatus: messageStatus,
          serverMsgId: serverMsgId,
          code: code,
        ),
      );

      // 添加到流中
      _messageStatusController.add({
        'messageId': messageId,
        'status': status,
        'serverMsgId': serverMsgId,
      });
    } catch (e, s) {
      error('❌ 处理消息状态变化失败: $e', s);
    }
  }

  /// 处理群聊撤回结果（仅请求方收到服务端拒绝；成功由广播 push 经状态监听上送）
  void _onGroupWithdrawResult(String msgId, bool success, String reason) {
    try {
      info('🗑️ 群聊撤回结果: msgId=$msgId, success=$success, reason=$reason');
      AppEvent.onGroupWithdrawResult.add({
        'msgId': msgId,
        'success': success,
        'reason': reason,
      });
    } catch (e, s) {
      error('❌ 处理群聊撤回结果失败: $e', s);
    }
  }

  /// 处理好友申请推送
  void _onFriendRequestPush(FriendRequestPush push) {
    try {
      final pushMessage = FriendRequestPushMessage(
        pushType: 1,
        requestId: _bytesToUuidString(push.requestId),
        fromUserId: _int64ToString(push.fromUserId),
        fromUserName: push.hasFromUserName() ? push.fromUserName : null,
        fromUserAvatar: push.hasFromUserAvatar() ? push.fromUserAvatar : null,
        toUserId: _int64ToString(push.toUserId),
        requestMessage: push.hasRequestMessage() ? push.requestMessage : null,
        status: push.status,
        statusText: null,
        handleTime: null,
        createTime: DateTime.fromMillisecondsSinceEpoch(
          push.createTime.toInt(),
        ),
        pushTitle: push.hasPushTitle() ? push.pushTitle : null,
        pushContent: push.hasPushContent() ? push.pushContent : null,
      );

      info(
        '🔔 分发好友申请推送: requestId=${pushMessage.requestId}, from=${pushMessage.fromUserId}',
      );
      AppEvent.onFriendRequestPush.add(pushMessage);
    } catch (e, s) {
      error('❌ 处理好友申请推送失败: $e', s);
    }
  }

  /// 处理好友响应推送
  void _onFriendResponsePush(FriendResponsePush push) {
    try {
      final pushMessage = FriendRequestPushMessage(
        pushType: 2,
        requestId: _bytesToUuidString(push.requestId),
        fromUserId: _int64ToString(push.fromUserId),
        fromUserName: push.hasFromUserName() ? push.fromUserName : null,
        fromUserAvatar: push.hasFromUserAvatar() ? push.fromUserAvatar : null,
        toUserId: _int64ToString(push.toUserId),
        requestMessage: null,
        status: push.status,
        statusText: null,
        handleTime: DateTime.fromMillisecondsSinceEpoch(
          push.responseTime.toInt(),
        ),
        createTime: DateTime.fromMillisecondsSinceEpoch(
          push.responseTime.toInt(),
        ),
        pushTitle: push.hasPushTitle() ? push.pushTitle : null,
        pushContent: push.hasPushContent() ? push.pushContent : null,
      );

      info(
        '🔔 分发好友响应推送: requestId=${pushMessage.requestId}, status=${pushMessage.status}',
      );
      AppEvent.onFriendRequestPush.add(pushMessage);

      // 好友申请通过后，刷新会话列表（服务端已创建系统消息会话）
      if (push.status == 1) {
        try {
          final conversationLogic = Get.find<ConversationLogic>();
          conversationLogic.loadConversations();
          info('🔔 好友申请已通过，触发会话列表刷新');
        } catch (e, s) {
          info('⚠️ 触发会话列表刷新失败（ConversationLogic可能未初始化）: $e');
        }
      }
    } catch (e, s) {
      error('❌ 处理好友响应推送失败: $e', s);
    }
  }

  String _int64ToString(Int64 value) {
    return value.toString();
  }

  String _bytesToUuidString(List<int> bytes) {
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    if (hex.length != 32) {
      return hex;
    }
    return '${hex.substring(0, 8)}-'
        '${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-'
        '${hex.substring(20, 32)}';
  }

  /// 更新会话列表（收到新消息时）
  void _updateConversationOnNewMessage(ChatMessage message) {
    try {
      info('📋 更新会话列表 - 收到新消息');

      final currentUserId = _appData.user.value.id;
      final isGroupMsg =
          message.chatId.isNotEmpty && ChatIdUtils.isGroupChat(message.chatId);
      // 从 chatId 中提取 groupId（格式: 100-2-{groupId}）
      String? parsedGroupId;
      if (isGroupMsg) {
        final parts = message.chatId.split('-');
        if (parts.length >= 3) {
          parsedGroupId = parts.skip(2).join('-');
        }
      }

      // 计算未读数
      final messageChatId = message.chatId;
      final currentOpenChatId = AppEvent.currentOpenChatId.value;
      final isChatOpen =
          messageChatId == currentOpenChatId && currentOpenChatId.isNotEmpty;
      // 未读按 member 状态分级（客户端半边）：本机参与过的通话 CALL_MSG 不递增未读
      // （在线成员分支服务端不管；群聊页未打开时参与成员不该看到 +1）
      var unreadCount = isChatOpen ? 0 : 1;
      if (unreadCount == 1 &&
          Get.isRegistered<CallManagerService>() &&
          isParticipatedCallMessage(
            msgType: message.type,
            content: message.content,
            participatedCallIds: CallManagerService.to.participatedCallIdSet,
          )) {
        unreadCount = 0;
      }

      // CH7W-009：判断发送者名称——自己显示「我」，其他用服务端携带的昵称
      // （fromNickname），无则留空。绝不回退为 userId 前 8 位（裸 ID 泄漏）。
      final String? senderName = isGroupMsg
          ? pushSenderName(
              fromUserId: message.fromUserId,
              currentUserId: currentUserId,
              fromNickname: message.fromNickname,
            )
          : null;

      final conversation = Conversation(
        name: isGroupMsg ? '' : message.fromUserId,
        headImage: 'assets/other_headImage.png',
        lastMessage: _formatLastMessage(message),
        timestamp: message.timestamp.millisecondsSinceEpoch.toString(),
        userId: currentUserId,
        unreadCount: unreadCount,
        targetUserId: isGroupMsg ? null : message.fromUserId,
        targetUserName: isGroupMsg ? null : message.fromUserId,
        targetUserAvatar: isGroupMsg ? null : 'assets/other_headImage.png',
        lastMsgFormat: message.type,
        lastMsgId: message.msgId,
        lastMsgTime: message.timestamp.millisecondsSinceEpoch,
        chatId: message.chatId,
        chatType: isGroupMsg ? 2 : 1,
        groupId: parsedGroupId,
        lastMessageSenderName: senderName,
        // CH7W-069：push 即时置位 [有人@我]（SDK DB 已同步置位，此处保证
        // 列表页不重载也能实时显示红字；清除只走真读点 clearAtMeFlag）。
        // 'all' = SDK 折入的 @所有人 标记，与 DB 置位口径一致
        atMeFlag:
            (message.mentionedUserIds ?? []).contains(currentUserId) ||
            (message.mentionedUserIds ?? []).contains('all'),
      );

      AppEvent.onConversationUpdated.add(conversation);
    } catch (e, s) {
      error('❌ 更新会话列表失败: $e', s);
    }
  }

  /// 转换消息状态
  MessageStatus _convertMessageStatus(XZLLMessageStatus sdkStatus) {
    switch (sdkStatus) {
      case XZLLMessageStatus.sending:
        return MessageStatus.sending;
      case XZLLMessageStatus.serverReceived:
        return MessageStatus.serverReceived;
      case XZLLMessageStatus.unRead:
        return MessageStatus.unRead;
      case XZLLMessageStatus.readed:
        return MessageStatus.readed;
      case XZLLMessageStatus.withdraw:
        return MessageStatus.withdraw;
      case XZLLMessageStatus.sendFailed:
        return MessageStatus.fail;
    }
  }

  /// 格式化最后消息
  String _formatLastMessage(ChatMessage message) {
    final summary = MessageType.getSummary(
      message.type,
      content: message.content,
    );
    if (summary.isEmpty) {
      return message.content.length > 20
          ? '${message.content.substring(0, 20)}...'
          : message.content;
    }
    // 如果是文本消息，summary就是content本身
    if (message.type == MessageType.text.code) {
      return message.content.length > 20
          ? '${message.content.substring(0, 20)}...'
          : message.content;
    }
    return summary;
  }

  /// IM连接成功后刷新Badge
  void _refreshBadgeOnConnected() {
    try {
      if (Get.isRegistered<BadgeService>()) {
        BadgeService.to.refreshBadge();
        info('📌 连接成功，已触发Badge刷新');
      }
    } catch (e, s) {
      error('❌ 连接成功后刷新Badge失败: $e', s);
    }
  }

  /// 收到新消息时更新Badge
  void _updateBadgeOnNewMessage(ChatMessage message) {
    try {
      if (Get.isRegistered<BadgeService>()) {
        // 判断当前聊天是否打开（打开的不计未读）
        final currentOpenChatId = AppEvent.currentOpenChatId.value;
        final isChatOpen =
            message.chatId == currentOpenChatId && currentOpenChatId.isNotEmpty;

        if (!isChatOpen && message.fromUserId != _appData.user.value.id) {
          BadgeService.to.incrementBadge();
          info('📌 收到新消息，Badge+1');
        } else {
          info('📌 当前聊天已打开，不增加Badge');
        }
      }
    } catch (e, s) {
      error('❌ 更新Badge失败: $e', s);
    }
  }

  @override
  void onClose() {
    _imClient.dispose();
    _messageStatusController.close();
    super.onClose();
  }

  // ==================== 音视频通话信令 ====================

  /// 发起通话邀请
  void sendCallOffer({
    required String sessionId,
    required String fromUserId,
    required String toUserId,
    required int callType,
    required String roomName,
    String fromUserName = '',
    String fromUserAvatar = '',
  }) {
    _imClient.sendCallOffer(
      toUserId: toUserId,
      callType: callType,
      roomName: roomName,
      sessionId: sessionId,
      fromUserName: fromUserName,
      fromUserAvatar: fromUserAvatar,
    );
    info('[Call] 发起通话邀请: to=$toUserId, type=$callType, room=$roomName');
  }

  /// 接听通话
  void sendCallAnswer({
    required String sessionId,
    required String fromUserId,
    required String toUserId,
    int action = 1,
  }) {
    _imClient.sendCallAnswer(
      sessionId: sessionId,
      fromUserId: fromUserId,
      toUserId: toUserId,
      action: action,
    );
    info('[Call] 发送通话应答: to=$toUserId, sessionId=$sessionId');
  }

  /// 拒绝通话
  void sendCallReject({
    required String sessionId,
    required String fromUserId,
    required String toUserId,
    int reason = 1,
  }) {
    _imClient.sendCallReject(
      sessionId: sessionId,
      fromUserId: fromUserId,
      toUserId: toUserId,
      reason: reason,
    );
    info('[Call] 拒绝通话: to=$toUserId, sessionId=$sessionId, reason=$reason');
  }

  /// 结束通话
  void sendCallEnd({
    required String sessionId,
    required String fromUserId,
    required String toUserId,
    int duration = 0,
  }) {
    _imClient.sendCallEnd(
      sessionId: sessionId,
      fromUserId: fromUserId,
      toUserId: toUserId,
      duration: duration,
    );
    info(
      '[Call] 结束通话: to=$toUserId, sessionId=$sessionId, duration=${duration}s',
    );
  }

  // ==================== 第四阶段：已读回执 + 输入状态 ====================

  /// 输入状态收到回调
  void _onTypingStatusReceived(String fromUserId, XZLLTypingType typingType) {
    final typingTypeValue = typingType == XZLLTypingType.typing ? 1 : 2;
    info(
      '[Typing] 收到输入状态: fromUserId=$fromUserId, typingType=$typingTypeValue',
    );

    // 通知UI层显示/隐藏"对方正在输入..."
    AppEvent.onTypingStatusChanged.add({
      'fromUserId': fromUserId,
      'typingType': typingTypeValue,
    });
  }

  /// 好友在线状态变更（CH7W-057）：转 AppEvent 广播给通讯录
  void _onFriendPresenceReceived(String fromUserId, bool online) {
    info('🔔 好友在线状态推送: fromUserId=$fromUserId online=$online');
    AppEvent.onFriendPresenceChanged.add({
      'fromUserId': fromUserId,
      'online': online,
    });
  }

  /// 通话信令收到回调
  void _onCallSignalingReceived(MsgType type, Uint8List payload) {
    try {
      switch (type) {
        case MsgType.CALL_PUSH:
          final push = call_pb.CallPush.fromBuffer(payload);
          // feat-call-group：群通话来电识别（groupId 非空且 scene==2）
          final isGroupPush =
              push.groupId.isNotEmpty && push.hasScene() && push.scene == 2;
          info(
            '[Call] 收到来电推送: from=${push.from}, callType=${push.callType}, room=${push.roomName}'
            '${isGroupPush ? ', groupId=${push.groupId}, scene=${push.scene}, groupName=${push.groupName}, inviteeCount=${push.inviteeCount}' : ''}',
          );
          AppEvent.onCallOffer.add(
            CallOfferMessage(
              sessionId: push.sessionId.toInt(),
              from: push.from.toInt(),
              to: push.to.toInt(),
              callType: push.callType,
              roomName: push.roomName,
              fromUserName: push.fromUserName,
              fromUserAvatar: push.fromUserAvatar,
              time: push.time.toInt(),
              // feat-call-group：群通话字段透传（c2c 不下发时为空/缺省）
              groupId: push.groupId.isNotEmpty ? push.groupId : null,
              scene: push.hasScene() ? push.scene : 1,
              groupName: push.hasGroupName() ? push.groupName : null,
              inviteeCount: push.hasInviteeCount() ? push.inviteeCount : null,
            ),
          );
          break;
        case MsgType.CALL_ANSWER:
          final req = CallAnswerReq.fromBuffer(payload);
          info('[Call] 对方接听: sessionId=${req.sessionId}');
          AppEvent.onCallAnswer.add({
            'sessionId': req.sessionId.toInt(),
            'from': req.from.toString(),
            'to': req.to.toString(),
            'action': req.action,
          });
          break;
        case MsgType.CALL_REJECT:
          final req = CallRejectReq.fromBuffer(payload);
          info('[Call] 对方拒绝: sessionId=${req.sessionId}, reason=${req.reason}');
          AppEvent.onCallReject.add({
            'sessionId': req.sessionId.toInt(),
            'from': req.from.toString(),
            'to': req.to.toString(),
            'reason': req.reason,
          });
          break;
        case MsgType.CALL_END:
          final req = call_pb.CallEndReq.fromBuffer(payload);
          info(
            '[Call] 对方挂断: sessionId=${req.sessionId}, duration=${req.duration}',
          );
          AppEvent.onCallEnd.add({
            'sessionId': req.sessionId.toInt(),
            'from': req.from.toString(),
            'to': req.to.toString(),
            'duration': req.duration,
            // feat-call-group 6.2：群通话 173 END 广播携带（单聊为空串/0，不影响按 sessionId 匹配）
            'groupId': req.groupId,
            'scene': req.scene,
          });
          break;
        default:
          break;
      }
    } catch (e, s) {
      error('[Call] 处理通话信令失败: $e', s);
    }
  }

  /// 已读回执收到回调
  void _onReadReceiptReceived(
    String chatId,
    String fromUserId,
    String lastReadMsgId,
    int chatType,
  ) {
    info(
      '[ReadReceipt] 收到已读回执: chatId=$chatId, fromUserId=$fromUserId, lastReadMsgId=$lastReadMsgId, chatType=$chatType',
    );

    // 通知UI层刷新消息气泡的已读状态
    AppEvent.onReadReceiptReceived.add({
      'chatId': chatId,
      'fromUserId': fromUserId,
      'lastReadMsgId': lastReadMsgId,
      'chatType': chatType,
    });
  }

  /// 发送已读回执（水位线机制）
  /// [chatId] 会话ID
  /// [lastReadMsgId] 最后已读消息ID
  /// [chatType] 会话类型：1=C2C单聊（默认），2=群聊
  void sendReadReceipt(
    String chatId,
    String lastReadMsgId, {
    int chatType = 1,
  }) {
    if (!_imClient.isConnected) {
      error('未连接到IM服务器，无法发送已读回执');
      return;
    }
    try {
      _imClient.sendReadReceipt(chatId, lastReadMsgId, chatType: chatType);
      info(
        '[ReadReceipt] 发送已读回执: chatId=$chatId, lastReadMsgId=$lastReadMsgId, chatType=$chatType',
      );
    } catch (e, s) {
      error('[ReadReceipt] 发送已读回执失败: $e', s);
    }
  }

  /// 发送输入状态通知
  /// [targetUserId] 目标用户ID
  /// [typingType] 输入类型: 1=正在输入, 0=停止输入
  void notifyTyping(String targetUserId, int typingType) {
    if (!_imClient.isConnected) {
      return; // 静默失败，输入状态非关键功能
    }
    try {
      _imClient.notifyTyping(targetUserId, typingType);
    } catch (e, s) {
      // 静默失败，不影响用户体验
      error('[Typing] 发送输入状态失败: $e', s);
    }
  }

  // ==================== 文件上传（带进度） ====================

  /// 发送文件消息（支持C2C和群聊，带上传进度回调）
  Future<void> sendFileMessageEx({
    required String chatId,
    required String filePath,
    required String fileName,
    int fileSize = 0,
    bool isGroup = false,
    void Function(double progress)? onProgress,
    XZLLMessageSendCallback? callback,
  }) async {
    try {
      bool sendSucceeded = false;
      await _imClient.sendFileMessageEx(
        chatId: chatId,
        filePath: filePath,
        fileName: fileName,
        fileSize: fileSize,
        isGroup: isGroup,
        onProgress: onProgress,
        callback: (success, {clientMsgId, serverMsgId, content, errorMsg}) {
          sendSucceeded = success;
          callback?.call(
            success,
            clientMsgId: clientMsgId,
            serverMsgId: serverMsgId,
            content: content,
            errorMsg: errorMsg,
          );
        },
      );
      if (sendSucceeded) {
        info('[File] 文件上传发送完成: $fileName');
      } else {
        error('[File] 文件上传发送失败: $fileName');
      }
    } catch (e, s) {
      error('[File] 文件上传发送失败: $e', s);
      callback?.call(false, errorMsg: '文件上传失败: $e');
    }
  }

  // ==================== 草稿管理 ====================

  /// 用户离开聊天界面时保存草稿
  Future<void> onUserLeaveChat(String chatId, String draftContent) async {
    try {
      await _imClient.onUserLeaveChat(chatId, draftContent);
      info('[Draft] 草稿已保存: chatId=$chatId');
    } catch (e, s) {
      error('[Draft] 保存草稿失败: $e', s);
    }
  }

  /// 用户进入聊天界面时加载草稿
  Future<String> onUserEnterChat(String chatId) async {
    try {
      return await _imClient.onUserEnterChat(chatId);
    } catch (e, s) {
      error('[Draft] 加载草稿失败: $e', s);
      return '';
    }
  }

  // ==================== 会话设置 ====================

  /// 本地消息搜索（按关键词模糊匹配）
  Future<List<ChatMessage>> searchMessagesLocal(
    String keyword, {
    int limit = 50,
  }) async {
    try {
      final sdkMessages = await _imClient.searchMessagesLocal(
        keyword,
        limit: limit,
      );
      return sdkMessages.map(_toChatMessage).toList();
    } catch (e, s) {
      error('❌ 本地消息搜索失败: $e', s);
      return [];
    }
  }

  /// 设置/取消消息收藏
  Future<void> setMessageFavorite(String msgId, bool favorite) async {
    try {
      await _imClient.setMessageFavorite(msgId, favorite);
      info('${favorite ? "⭐" : "☆"} 消息收藏状态已更新: $msgId');
    } catch (e, s) {
      error('❌ 更新消息收藏状态失败: $e', s);
    }
  }

  /// 获取收藏的消息列表
  Future<List<ChatMessage>> getFavoriteMessages({
    int limit = 50,
    int offset = 0,
  }) async {
    try {
      final sdkMessages = await _imClient.getFavoriteMessages(
        limit: limit,
        offset: offset,
      );
      return sdkMessages.map(_toChatMessage).toList();
    } catch (e, s) {
      error('❌ 获取收藏消息失败: $e', s);
      return [];
    }
  }

  /// 获取本地群通话 CALL 消息（feat-call-group 8.2）
  ///
  /// type=12 且带 groupId 的群消息；用于通话历史/未接红点补齐被邀成员的群通话记录
  /// （/history REST 按 callerId/calleeId 过滤，群通话 calleeId=null 只回主叫）。
  Future<List<ChatMessage>> getGroupCallMessages({int limit = 100}) async {
    try {
      final sdkMessages = await _imClient.getGroupCallMessages(limit: limit);
      return sdkMessages.map(_toChatMessage).toList();
    } catch (e, s) {
      error('❌ 获取群通话消息失败: $e', s);
      return [];
    }
  }

  /// 发送群聊@消息
  Future<ChatMessage?> sendGroupTextMessageWithMention({
    required String groupId,
    required String content,
    required List<String> mentionedUserIds,
    String? replyToMsgId,
    String? replyToContent,
    String? replyToUser,
  }) async {
    if (!_imClient.isConnected) {
      error('未连接到IM服务器');
      return null;
    }
    try {
      final completer = Completer<ChatMessage?>();
      final chatId = ChatIdUtils.generateGroupChatId(groupId);
      final message = ChatMessage(
        clientMsgId: '',
        msgId: '',
        content: content,
        fromUserId: _appData.user.value.id,
        toUserId: groupId,
        type: 1,
        status: MessageStatus.sending,
        timestamp: DateTime.now(),
        chatId: chatId,
        replyToMsgId: replyToMsgId,
        replyToContent: replyToContent,
        replyToUser: replyToUser,
      );

      ReplyInfo? replyInfo;
      if (replyToMsgId != null && replyToMsgId.isNotEmpty) {
        replyInfo = ReplyInfo(
          replyToMsgId: ProtoConverterUtil.snowflakeStringToInt64(replyToMsgId),
          replyToUserId: replyToUser != null
              ? ProtoConverterUtil.snowflakeStringToInt64(replyToUser)
              : Int64.ZERO,
          replyToContent: replyToContent ?? '',
          replyToFormat: 1,
        );
      }

      await _imClient.sendGroupTextMessageWithMention(
        groupId: groupId,
        content: content,
        mentionedUserIds: mentionedUserIds,
        replyInfo: replyInfo,
        callback:
            (
              bool success, {
              String? clientMsgId,
              String? serverMsgId,
              String? content,
              String? errorMsg,
            }) {
              _handleSendCallback(
                message: message,
                success: success,
                clientMsgId: clientMsgId,
                serverMsgId: serverMsgId,
                content: content,
                errorMsg: errorMsg,
                completer: completer,
              );
            },
      );
      return await completer.future;
    } catch (e, s) {
      error('❌ 发送群聊@消息失败: $e', s);
      return null;
    }
  }

  /// 设置会话免打扰
  /// 设置会话免打扰
  Future<void> muteConversation(String chatId, bool muted) async {
    try {
      await _imClient.muteConversation(chatId, muted);
      info('[Conversation] 免打扰设置: chatId=$chatId, muted=$muted');
    } catch (e, s) {
      error('[Conversation] 设置免打扰失败: $e', s);
    }
  }

  /// 设置会话置顶
  Future<void> pinConversation(String chatId, bool pinned) async {
    try {
      await _imClient.pinConversation(chatId, pinned);
      info('[Conversation] 置顶设置: chatId=$chatId, pinned=$pinned');
    } catch (e, s) {
      error('[Conversation] 设置置顶失败: $e', s);
    }
  }
}
