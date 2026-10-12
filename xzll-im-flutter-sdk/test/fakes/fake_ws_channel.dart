import 'dart:async';
import 'dart:typed_data';

import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// 测试用假 WebSocket channel。
///
/// - [onSent]：sink.add 被调用时的同步钩子，供 broker 路由发送字节。
/// - [throwOnAdd]：为 true 时 sink.add 抛异常，模拟底层 WS 写失败（触发 SDK 退避重试）。
/// - [inject]：服务端 → 本端，注入字节驱动 SDK _onMessage。
/// - [simulateServerClose]：关闭 inbound，触发 SDK onDone（断联）。
class FakeWsChannel extends StreamChannelMixin<dynamic>
    implements WebSocketChannel {
  FakeWsChannel({this.onSent, this.throwOnAdd = false});

  final void Function(List<int> bytes)? onSent;
  bool throwOnAdd;

  final StreamController<dynamic> _inbound =
      StreamController<dynamic>.broadcast();
  final List<List<int>> sentFrames = [];
  final List<List<int>> receivedFrames = [];
  int sentCount = 0;
  bool _closed = false;

  /// 是否已被关闭（close() 或 sink.close() 触发）。
  /// 用于断言「connect 重建 channel 前关闭旧 channel」。
  bool get isClosed => _closed;

  /// 服务端 → 本端：注入原始字节。
  void inject(List<int> bytes) {
    if (_closed) return;
    receivedFrames.add(bytes);
    _inbound.add(Uint8List.fromList(bytes));
  }

  /// 模拟服务端关闭连接 → 触发 SDK stream.listen 的 onDone。
  void simulateServerClose() {
    _closed = true;
    _inbound.addError(StateError('connection reset by peer'));
    _inbound.close();
  }

  @override
  Stream<dynamic> get stream => _inbound.stream;

  @override
  WebSocketSink get sink => _FakeWsSink(this);

  @override
  String? get protocol => null;

  @override
  int? get closeCode => null;

  @override
  String? get closeReason => null;

  @override
  Future<void> get ready => Future<void>.value();

  @override
  Future<void> close([int? closeCode, String? reason]) async {
    _closed = true;
    await _inbound.close();
  }
}

class _FakeWsSink implements WebSocketSink {
  _FakeWsSink(this.channel);
  final FakeWsChannel channel;

  @override
  void add(dynamic data) {
    if (channel.throwOnAdd) {
      // 用通用 Exception 而非 StateError：sendTextMessage 的 `on StateError`
      // 分支会把 StateError 误当"DB 未初始化"，走不到 _markMessageFailed。
      throw Exception('FakeWsChannel: sink.add 模拟底层 WS 写失败');
    }
    final bytes = data is Uint8List
        ? data.toList()
        : (data as List).cast<int>();
    channel.sentFrames.add(bytes);
    channel.sentCount++;
    channel.onSent?.call(bytes);
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future addStream(Stream<dynamic> stream) async {
    await for (final data in stream) {
      add(data);
    }
  }

  @override
  Future close([int? closeCode, String? reason]) async {
    await channel.close();
  }

  @override
  Future get done => Future.value();
}
