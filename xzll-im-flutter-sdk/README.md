# XZLL IM SDK for Flutter

[![GitHub Stars](https://img.shields.io/github/stars/598572/xzll-im-sdk?style=flat-square&logo=github)](https://github.com/598572/xzll-im-sdk)
[![GitHub Issues](https://img.shields.io/github/issues/598572/xzll-im-sdk?style=flat-square)](https://github.com/598572/xzll-im-sdk/issues)
[![License](https://img.shields.io/badge/License-Community%20Learning-blue)](./LICENSE)
[![Pub Version](https://img.shields.io/pub/v/xzll_im_sdk?style=flat-square)](https://pub.dev/packages/xzll_im_sdk)

> 企业级即时通讯SDK，支持单聊、群聊、好友管理等功能

## ✨ 特性

- ✅ **实时消息收发** - 基于WebSocket长连接，低延迟
- ✅ **消息已读回执** - 支持消息已读/未读状态
- ✅ **消息撤回** - 支持撤回已发送的消息
- ✅ **自动重连** - 网络断开自动重连
- ✅ **Protobuf协议** - 高效的二进制协议
- ✅ **连接状态监听** - 实时监听连接状态
- ✅ **简单易用** - 3行代码即可集成

## 📦 安装

在 `pubspec.yaml` 中添加依赖：

```yaml
dependencies:
  xzll_im_sdk: ^1.0.0
```

或使用命令行：

```bash
flutter pub add xzll_im_sdk
```

## 🚀 快速开始

### 1. 导入SDK

```dart
import 'package:xzll_im_sdk/xzll_im_sdk.dart';
```

### 2. 初始化SDK

```dart
// 创建配置
final config = XZLLIMConfig.dev(
  appId: 'your-app-id',
  baseUrl: 'http://your-server.com:8080',
  wsBaseUrl: 'ws://your-server.com:8081',
);

// 初始化SDK
XZLLIMClient().init(config);
```

### 3. 连接服务器

```dart
XZLLIMClient().connect(
  userId,
  token,
  refreshToken,
  callback: (success, {errorMsg}) {
    if (success) {
      print('连接成功');
    } else {
      print('连接失败: $errorMsg');
    }
  },
);
```

### 4. 设置消息监听

```dart
// 监听新消息
XZLLIMClient().setMessageListener((message) {
  print('收到新消息: ${message.content}');
});

// 监听消息状态变化
XZLLIMClient().setMessageStatusListener((messageId, status) {
  print('消息状态变化: $messageId -> $status');
});
```

### 5. 发送消息

```dart
XZLLIMClient().sendTextMessage(
  toUserId,
  'Hello, World!',
  callback: (success, {clientMsgId, errorMsg}) {
    if (success) {
      print('消息已发送: $clientMsgId');
    } else {
      print('发送失败: $errorMsg');
    }
  },
);
```

## 📖 核心API

### XZLLIMClient

SDK的核心类，采用单例模式。

#### 初始化

```dart
XZLLIMClient().init(XZLLIMConfig config)
```

#### 连接管理

```dart
// 连接
XZLLIMClient().connect(userId, token, refreshToken)

// 断开连接
XZLLIMClient().disconnect()

// 获取连接状态
bool isConnected = XZLLIMClient().isConnected

// 监听连接状态
XZLLIMClient().connectionStatusStream.listen((status) {
  print('连接状态: $status');
});
```

#### 消息管理

```dart
// 发送文本消息
XZLLIMClient().sendTextMessage(toUserId, content)

// 发送已读确认
XZLLIMClient().sendReadAck(clientMsgId, serverMsgId, fromUserId, toUserId)

// 撤回消息
XZLLIMClient().withdrawMessage(msgId, fromUserId, toUserId)
```

#### 监听器

```dart
// 设置消息接收监听
XZLLIMClient().setMessageListener((XZLLIMMessage message) {})

// 设置消息状态监听
XZLLIMClient().setMessageStatusListener((String messageId, int status) {})
```

### XZLLIMConfig

SDK配置类。

#### 开发环境

```dart
final config = XZLLIMConfig.dev(
  appId: 'your-app-id',
  baseUrl: 'http://127.0.0.1:8080',
  wsBaseUrl: 'ws://127.0.0.1:8081',
);
```

#### 生产环境

```dart
final config = XZLLIMConfig.prod(
  appId: 'your-app-id',
  baseUrl: 'https://api.your-server.com',
  wsBaseUrl: 'wss://ws.your-server.com',
);
```

### XZLLIMMessage

消息模型。

```dart
class XZLLIMMessage {
  final String clientMsgId;      // 客户端消息ID
  final String msgId;            // 服务端消息ID
  final String fromUserId;       // 发送人ID
  final String toUserId;         // 接收人ID
  final String content;          // 消息内容
  final int type;                // 消息类型
  final DateTime timestamp;      // 消息时间
  final XZLLMessageStatus status;// 消息状态
  final String chatId;           // 会话ID
}
```

## 🔧 配置选项

| 参数 | 类型 | 默认值 | 说明 |
|------|------|--------|------|
| `baseUrl` | String | - | HTTP API地址 |
| `wsBaseUrl` | String | - | WebSocket地址 |
| `appId` | String | - | 应用ID |
| `enableDebugLog` | bool | false | 是否启用调试日志 |
| `connectionTimeout` | int | 30 | 连接超时（秒） |
| `receiveTimeout` | int | 30 | 接收超时（秒） |
| `webSocketRetryCount` | int | 3 | WebSocket重试次数 |

## 📝 完整示例

```dart
import 'package:flutter/material.dart';
import 'package:xzll_im_sdk/xzll_im_sdk.dart';

void main() {
  runApp(MyApp());
}

class MyApp extends StatefulWidget {
  @override
  _MyAppState createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  final _imClient = XZLLIMClient();

  @override
  void initState() {
    super.initState();
    _initSDK();
  }

  Future<void> _initSDK() async {
    // 1. 初始化SDK
    final config = XZLLIMConfig.dev(
      appId: 'your-app-id',
    );
    _imClient.init(config);

    // 2. 设置监听器
    _imClient.setMessageListener((message) {
      print('收到新消息: ${message.content}');
      // 更新UI
      setState(() {});
    });

    _imClient.setMessageStatusListener((messageId, status) {
      print('消息状态变化: $messageId -> $status');
      setState(() {});
    });

    // 3. 连接服务器
    _imClient.connect(
      'user-id',
      'token',
      'refresh-token',
      callback: (success, {errorMsg}) {
        print(success ? '连接成功' : '连接失败: $errorMsg');
      },
    );
  }

  Future<void> _sendMessage() async {
    _imClient.sendTextMessage(
      'target-user-id',
      'Hello, SDK!',
      callback: (success, {clientMsgId, errorMsg}) {
        print(success ? '发送成功' : '发送失败: $errorMsg');
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: Text('XZLL IM SDK Demo')),
        body: Center(
          child: ElevatedButton(
            onPressed: _sendMessage,
            child: Text('发送消息'),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _imClient.dispose();
    super.dispose();
  }
}
```

## 🔗 相关项目

- [xzll-im-server](https://github.com/598572/xzll-im-server) - IM服务端
- [xzll-im-flutter-client](https://github.com/598572/xzll-im-flutter-client) - Flutter客户端示例

## 📄 许可证

本项目采用《OkIM社区学习版许可协议》，免费用于非商业学习、教学、研究和实验；本许可覆盖内容的商业使用须事先取得作者书面授权。完整条款见LICENSE，第三方材料说明见OkIM仓库根目录NOTICE.md。

## 🤝 贡献

欢迎提交 Issue 和 Pull Request！

## 📮 联系方式

- GitHub: https://github.com/598572
- Email: h163361631@163.com

---

如果这个项目对你有帮助，请给个⭐️Star支持一下！
