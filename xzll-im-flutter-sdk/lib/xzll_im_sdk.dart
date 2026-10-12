/// XZLL IM SDK for Flutter
///
/// 企业级即时通讯SDK，支持单聊、群聊、好友管理等功能
///
/// ## 快速开始
///
/// ```dart
/// import 'package:xzll_im_sdk/xzll_im_sdk.dart';
///
/// // 1. 初始化SDK
/// final config = XZLLIMConfig.dev(
///   appId: 'your-app-id',
///   baseUrl: 'http://your-server.com',
///   wsBaseUrl: 'ws://your-server.com',
/// );
/// XZLLIMClient().init(config);
///
/// // 2. 连接服务器
/// XZLLIMClient().connect(
///   userId,
///   token,
///   refreshToken,
///   callback: (success, {errorMsg}) {
///     if (success) {
///       print('连接成功');
///     } else {
///       print('连接失败: $errorMsg');
///     }
///   },
/// );
///
/// // 3. 设置消息监听
/// XZLLIMClient().setMessageListener((message) {
///   print('收到新消息: ${message.content}');
/// });
///
/// // 4. 发送消息
/// XZLLIMClient().sendTextMessage(
///   toUserId,
///   'Hello, World!',
///   callback: (success, {clientMsgId, errorMsg}) {
///     if (success) {
///       print('消息已发送: $clientMsgId');
///     }
///   },
/// );
/// ```
///
/// ## 核心功能
///
/// - ✅ 实时消息收发（WebSocket长连接）
/// - ✅ 消息已读回执
/// - ✅ 消息撤回
/// - ✅ 自动重连
/// - ✅ Protobuf高效协议
/// - ✅ 连接状态监听
///
/// ## 文档
///
/// - [完整文档](https://github.com/598572/xzll-im-sdk)
/// - [API参考](https://github.com/598572/xzll-im-sdk/blob/main/doc/api.md)
library xzll_im_sdk;

// 核心类
export 'src/core/xzll_im_client.dart';
export 'src/core/xzll_im_callbacks.dart';
export 'src/core/chat_session_manager.dart'; // ✅ 会话管理器

// 配置
export 'src/config/xzll_im_config.dart';

// 模型
export 'src/models/xzll_im_message.dart';
export 'src/models/xzll_im_user.dart';

// 工具类
export 'src/utils/chat_id_utils.dart';
export 'src/utils/logger.dart';
export 'src/utils/proto_converter_util.dart';
export 'src/utils/uuid_generator.dart';

// Protobuf定义
export 'protos/generated/im_message.pb.dart';
export 'protos/generated/im_message.pbserver.dart';
export 'protos/generated/im_message.pbenum.dart';
export 'protos/generated/im_message.pbjson.dart';
