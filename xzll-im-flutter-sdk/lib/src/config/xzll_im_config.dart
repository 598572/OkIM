import 'package:xzll_im_sdk/src/utils/logger.dart';

/// XZLL IM SDK 配置类
///
/// 用于配置SDK的服务器地址、超时时间等参数
class XZLLIMConfig {
  /// 基础URL (HTTP)
  final String baseUrl;

  /// WebSocket URL
  final String wsBaseUrl;

  /// 是否启用调试日志
  final bool enableDebugLog;

  /// 连接超时时间（秒）
  final int connectionTimeout;

  /// 接收超时时间（秒）
  final int receiveTimeout;

  /// WebSocket重试次数
  final int webSocketRetryCount;

  /// 应用ID
  final String appId;

  XZLLIMConfig({
    required this.baseUrl,
    required this.wsBaseUrl,
    required this.appId,
    this.enableDebugLog = false,
    this.connectionTimeout = 30,
    this.receiveTimeout = 30,
    this.webSocketRetryCount = 3,
  }) {
    if (enableDebugLog) {
      XZLLLogger.enable();
      XZLLLogger.i('XZLL IM SDK 配置完成');
      XZLLLogger.i('  - baseUrl: $baseUrl');
      XZLLLogger.i('  - wsBaseUrl: $wsBaseUrl');
      XZLLLogger.i('  - appId: $appId');
      XZLLLogger.i('  - enableDebugLog: $enableDebugLog');
    }
  }

  /// 创建开发环境配置
  factory XZLLIMConfig.dev({
    required String appId,
    String baseUrl = 'http://47.93.209.60:8090',
    String wsBaseUrl = 'ws://47.93.209.60:8090',
  }) {
    return XZLLIMConfig(
      baseUrl: baseUrl,
      wsBaseUrl: wsBaseUrl,
      appId: appId,
      enableDebugLog: true,
    );
  }

  /// 创建测试环境配置
  factory XZLLIMConfig.test({
    required String appId,
    String baseUrl = 'http://test-server.example.com',
    String wsBaseUrl = 'ws://test-server.example.com',
  }) {
    return XZLLIMConfig(
      baseUrl: baseUrl,
      wsBaseUrl: wsBaseUrl,
      appId: appId,
      enableDebugLog: true,
    );
  }

  /// 创建生产环境配置
  factory XZLLIMConfig.prod({
    required String appId,
    required String baseUrl,
    required String wsBaseUrl,
  }) {
    return XZLLIMConfig(
      baseUrl: baseUrl,
      wsBaseUrl: wsBaseUrl,
      appId: appId,
      enableDebugLog: false,
    );
  }

  /// 获取WebSocket连接URL
  String getWebSocketUrl(String userId) {
    // 根据服务端的实际WebSocket端点格式进行调整
    return '$wsBaseUrl/websocket?userId=$userId';
  }

  /// 获取登录URL
  String get loginUrl => '$baseUrl/xzll/im/auth/login';

  /// 获取刷新Token URL
  String get refreshTokenUrl => '$baseUrl/xzll/im/auth/refreshToken';

  /// 获取登出URL
  String get logoutUrl => '$baseUrl/xzll/im/auth/logout';

  /// 获取好友列表URL
  String get friendListUrl => '$baseUrl/xzll/im/friend/list';

  /// 获取添加好友URL
  String get addFriendUrl => '$baseUrl/xzll/im/friend/add';

  /// 获取删除好友URL
  String get deleteFriendUrl => '$baseUrl/xzll/im/friend/delete';

  /// 获取搜索用户URL
  String get searchUserUrl => '$baseUrl/xzll/im/user/search';

  /// 获取好友请求列表URL
  String get friendRequestListUrl => '$baseUrl/xzll/im/friend/request/list';

  /// 获取处理好友请求URL
  String get handleFriendRequestUrl => '$baseUrl/xzll/im/friend/request/handle';

  /// 获取会话列表URL
  String get conversationListUrl => '$baseUrl/im-business/api/chat/lastChatList';

  /// 获取删除会话URL
  String get conversationDeleteUrl => '$baseUrl/xzll/im/conversation/delete';

  /// 获取聊天历史URL（C2C）
  String get chatHistoryUrl => '$baseUrl/im-business/api/chat/c2c/history';

  /// 获取群聊历史URL
  String get groupHistoryUrl => '$baseUrl/im-business/api/chat/group/history';

  /// 群已读增量查询URL（feat-group-read-count-refresh）
  String get groupReadCountsUrl => '$baseUrl/im-business/api/chat/group/read-counts';

  /// 获取群消息已读/未读详情URL（feat-group-read-count）
  String get groupReadDetailUrl => '$baseUrl/im-business/api/chat/group/readDetail';

  // ==================== 媒体上传 URL ====================

  /// 图片上传URL（对应后端 /api/file/uploadImage）
  String get uploadImageUrl => '$baseUrl/im-business/api/file/uploadImage';

  /// 语音上传URL（对应后端 /api/file/uploadVoice）
  String get uploadVoiceUrl => '$baseUrl/im-business/api/file/uploadVoice';

  /// 视频上传URL（对应后端 /api/file/uploadVideo）
  String get uploadVideoUrl => '$baseUrl/im-business/api/file/uploadVideo';

  /// 文件上传URL（对应后端 /api/file/uploadFile）
  String get uploadFileUrl => '$baseUrl/im-business/api/file/uploadFile';
}
