/// 环境配置文件 - 支持多环境配置
///
/// 使用方法：
/// 1. 修改 AppConfig 中的 environment 字段来切换环境
/// 2. 或者在编译时通过 --dart-define 参数指定环境
///
/// 编译示例：
/// flutter build apk --dart-define=ENVIRONMENT=production
/// flutter run --dart-define=ENVIRONMENT=development
library;

import 'app_config.dart';

/// 环境配置类
class AppConfigEnv {
  /// 从环境变量或编译参数获取当前环境
  static AppEnvironment get currentEnvironment {
    const envString = String.fromEnvironment('ENVIRONMENT');

    if (envString.isEmpty) {
      // 如果没有指定环境变量，使用 AppConfig 中的默认环境
      return AppConfig.environment;
    }

    switch (envString.toLowerCase()) {
      case 'dev':
        return AppEnvironment.dev;
      case 'test':
        return AppEnvironment.test;
      case 'prod':
        return AppEnvironment.prod;
      default:
        return AppConfig.environment;
    }
  }

  /// 从编译参数获取 HOST 覆盖
  static String? get _hostOverride {
    const host = String.fromEnvironment('HOST');
    return host.isEmpty ? null : host;
  }

  /// 从编译参数获取 HTTP_PORT 覆盖
  static int? get _httpPortOverride {
    const portStr = String.fromEnvironment('HTTP_PORT');
    if (portStr.isEmpty) return null;
    return int.tryParse(portStr);
  }

  /// 从编译参数获取 WS_PORT 覆盖
  static int? get _wsPortOverride {
    const portStr = String.fromEnvironment('WS_PORT');
    if (portStr.isEmpty) return null;
    return int.tryParse(portStr);
  }

  /// 获取当前环境的服务器配置
  /// 支持通过 --dart-define 覆盖 host/port
  static ServerConfig get serverConfig {
    // 先获取基础配置
    final ServerConfig base;
    switch (currentEnvironment) {
      case AppEnvironment.dev:
        base = ServerConfig.development();
      case AppEnvironment.test:
        base = ServerConfig.testing();
      case AppEnvironment.prod:
        base = ServerConfig.production();
    }

    // 如果有 dart-define 覆盖，应用覆盖
    final host = _hostOverride ?? base.host;
    final httpPort = _httpPortOverride ?? base.httpPort;
    final wsPort = _wsPortOverride ?? base.wsPort;

    if (host != base.host || httpPort != base.httpPort || wsPort != base.wsPort) {
      return ServerConfig(
        host: host,
        httpPort: httpPort,
        wsPort: wsPort,
        useHttps: base.useHttps,
        enableDebugLog: base.enableDebugLog,
        connectionTimeout: base.connectionTimeout,
        receiveTimeout: base.receiveTimeout,
        webSocketRetryCount: base.webSocketRetryCount,
      );
    }

    return base;
  }
}

/// 服务器配置类
class ServerConfig {
  final String host;
  final int httpPort; // HTTP端口
  final int wsPort; // WebSocket端口
  final bool useHttps;
  final bool enableDebugLog;
  final int connectionTimeout;
  final int receiveTimeout;
  final int webSocketRetryCount;

  const ServerConfig({
    required this.host,
    required this.httpPort,
    required this.wsPort,
    this.useHttps = false,
    this.enableDebugLog = false,
    this.connectionTimeout = 30,
    this.receiveTimeout = 30,
    this.webSocketRetryCount = 3,
  });

  /// 个人开发环境配置（适用于在本机启动后台所有服务）
  factory ServerConfig.development() => const ServerConfig(
    host: '47.93.209.60', // 云服务器IP
    httpPort: 8090, // HTTP接口端口
    wsPort: 8090, // WebSocket端口
    useHttps: false,
    enableDebugLog: true,
    connectionTimeout: 30,
    receiveTimeout: 30,
    webSocketRetryCount: 5,
  );

  /// 测试环境配置
  factory ServerConfig.testing() => const ServerConfig(
    host: '47.93.209.60', // 云服务器IP
    httpPort: 8090, // HTTP接口端口
    wsPort: 8090, // WebSocket端口
    useHttps: false,
    enableDebugLog: true,
    connectionTimeout: 20,
    receiveTimeout: 20,
    webSocketRetryCount: 3,
  );

  /// 生产环境配置
  factory ServerConfig.production() => const ServerConfig(
    host: '47.93.209.60', // 云服务器IP
    httpPort: 8090,
    wsPort: 8090,
    useHttps: false,
    enableDebugLog: false,
    connectionTimeout: 15,
    receiveTimeout: 15,
    webSocketRetryCount: 3,
  );

  /// HTTP协议基础URL
  String get baseUrl => '${useHttps ? 'https' : 'http'}://$host:$httpPort';

  /// WebSocket协议基础URL
  String get wsBaseUrl => '${useHttps ? 'wss' : 'ws'}://$host:$wsPort';

  /// WebSocket连接URL
  String getWebSocketUrl(String userId) => '$wsBaseUrl/websocket?userId=$userId';
}
