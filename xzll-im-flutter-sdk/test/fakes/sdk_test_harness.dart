import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xzll_im_sdk/src/config/xzll_im_config.dart';
import 'package:xzll_im_sdk/src/core/xzll_im_client.dart';

import 'fake_ws_channel.dart';
import 'in_memory_broker.dart';

/// 测试沙箱：持有单例 client + broker，封装 FFI DB 初始化与连接编排。
///
/// 每个 test 的 setUp：
///   s = bootstrap();          // init FFI + config（同步）
///   await s.client.reset();   // 清单例状态（异步，必调）
/// 然后用 [connectAs] 以某身份连接 broker。
class TestSandbox {
  final XZLLIMClient client = XZLLIMClient();
  final InMemoryBroker broker = InMemoryBroker();
  final Map<String, FakeWsChannel> _channels = {};
  final String databasesPath;

  TestSandbox(this.databasesPath);

  /// 用 [userId] 身份连接（注入 broker 提供的 fake channel）。
  /// 多次调用 = 断线重连：broker.register 返回新 channel，client.connect 重设 _channel。
  Future<void> connectAs(String userId) async {
    // sqflite 的 getDatabasesPath() 由 factory 决定（FFI 默认是相对 .dart_tool 目录，
    // 跨测试/跨运行残留旧 DB 行），每次连接前把库目录指向本用例临时目录。
    await databaseFactory.setDatabasesPath(databasesPath);
    final channel = broker.register(userId);
    _channels[userId] = channel;
    await client.connect(
      userId,
      'tok-$userId',
      'rt-$userId',
      channelFactory: (url, headers, ping) => channel,
    );
    // 让 connect 内 fire-and-forget 的 _flushPendingMessages / syncOfflineMessages 落地
    await pump();
  }

  FakeWsChannel channelOf(String userId) => _channels[userId]!;

  /// 推进多轮 microtask/event，让 SDK 异步链（broker 注入→_onMessage→await DB→listener）稳定落地。
  /// 单次 Future.delayed 只推一拍，不足以跑完 _handleAckMessage 的 await 链，故循环多拍。
  Future<void> pump([int ms = 5]) async {
    for (var i = 0; i < 4; i++) {
      await Future<void>.delayed(Duration(milliseconds: ms));
    }
  }
}

/// 初始化 FFI（真 sqlite 落临时目录，不碰 native）+ 一个最小 config。
/// 每个 setUp 调一次。
TestSandbox bootstrap() {
  // 1) 初始化测试 binding：SDK 的 MediaCacheManager 走 path_provider platform channel，
  //    纯 Dart 测试里需先 ensureInitialized + mock，否则 platform channel 抛异常。
  TestWidgetsFlutterBinding.ensureInitialized();
  // 每个测试用例独立临时目录，避免 sqflite 文件跨用例/跨运行残留
  // （旧行会被 _findExistingMessageRow 判重，导致群推/推送监听回调不触发）。
  final tmpDir = Directory.systemTemp.createTempSync('xzll_sdk_test_');
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  pathChannel.setMockMethodCallHandler((call) async => tmpDir.path);
  addTearDown(() {
    pathChannel.setMockMethodCallHandler(null);
    try {
      tmpDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  // 2) sqflite 走 FFI：真 sqlite 落临时目录，不碰 native、不依赖设备。
  final sandbox = TestSandbox(tmpDir.path);
  sandbox.client.init(XZLLIMConfig(
    baseUrl: 'http://localhost:0',
    wsBaseUrl: 'ws://localhost:0',
    appId: 'test',
  ));
  return sandbox;
}
