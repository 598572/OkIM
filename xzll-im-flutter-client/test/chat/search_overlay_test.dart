import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/screens/chat/search_overlay.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import '../helpers/chat_logic_test_helper.dart';

// fix-client-ui-quality P0：钉住 SearchOverlay 重写后渲染/重渲染/卸载不抛异常
// （根治点击搜索结果触发 _owner != null）。范式同 chat_message_list_body_test。
//
// 注：onTap → jumpToMessage 的真实滚动竞态（ScrollController + lazy ListView）和
// _owner!=null 场景，widget test 受限于 TextField 光标周期动画 + jumpToMessage 的
// Timer/snackbar，复现不了真实滚动；这部分靠真机四源验证（im-evidence，见 plan
// 阶段 5）。这里钉住渲染层不抛。
class _MockIMSDKManager extends Mock implements IMSDKManager {}

Widget _wrap(Widget child) => GetMaterialApp(
  home: Scaffold(body: SizedBox(width: 400, height: 800, child: child)),
);

/// reviewer P2：本文件 enterText 触发防抖后会真实请求 UserApi 静态方法，
/// 此前直连测试服（47.93.209.60），「无网络失败态」假设不成立且有 flake 风险。
/// 静态方法无法 mocktail 打桩 → 用 HttpOverrides 在 socket 层拦下：
/// 默认回 200+空 messages（成功路径，渲染层数据仍由测试预注入 searchResults），
/// 「搜索失败」例显式置 500。全文件零真实出网。
const String _kStubOkBody =
    '{"code":1,"msg":"ok","data":{"messages":[],"total":0}}';

class _SearchStubOverrides extends HttpOverrides {
  static int status = 200;

  @override
  HttpClient createHttpClient(SecurityContext? context) => _StubHttpClient();
}

class _StubHttpClient implements HttpClient {
  // package:http 的 IOClient.send 走 openUrl；dart:io NetworkImage 直连走
  // getUrl——两个入口都显式实现，杜绝 noSuchMethod 返回 null 的隐患。
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _StubRequest();

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _StubRequest();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// 按 http 1.6.0 IOClient.send 的真实调用链显式实现：
/// openUrl → 设 followRedirects/maxRedirects/contentLength/persistentConnection
/// → headers.set → stream.pipe(request)=addStream+close → 消费 response 的
/// statusCode/contentLength/headers/isRedirect/redirects/persistentConnection/
/// reasonPhrase/compressionState。这些成员一个都不能落到 noSuchMethod=null。
class _StubRequest implements HttpClientRequest {
  @override
  HttpHeaders get headers => _StubHttpHeaders();

  @override
  set followRedirects(bool value) {}

  @override
  set maxRedirects(int value) {}

  @override
  set contentLength(int value) {}

  @override
  set persistentConnection(bool value) {}

  // ===== IOSink（stream.pipe 的消费者侧）=====
  @override
  void add(List<int> data) {}

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final _ in stream) {}
  }

  @override
  Future<dynamic> flush() async {}

  @override
  void write(Object? object) {}

  @override
  Future<HttpClientResponse> close() async => _StubResponse();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _StubHttpHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  void forEach(void Function(String name, List<String> values) action) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _StubResponse extends Stream<List<int>> implements HttpClientResponse {
  static const List<int> _bytes = [];

  @override
  int get statusCode => _SearchStubOverrides.status;

  @override
  int get contentLength => 0;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  String get reasonPhrase => 'OK';

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  bool get isRedirect => false;

  @override
  bool get persistentConnection => false;

  @override
  HttpHeaders get headers => _StubHttpHeaders();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return (_bytes.isEmpty && _SearchStubOverrides.status == 200
            ? Stream<List<int>>.fromIterable([
                utf8.encode(_kStubOkBody),
              ])
            : Stream<List<int>>.fromIterable(const <List<int>>[]))
        .listen(onData,
            onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _MockIMSDKManager mockSdk;
  late ChatLogic logic;

  setUp(() {
    Get.testMode = true;
    registerFallbackValue(makeMessage());
    registerFallbackValue('');
    final appData = AppData()..user.value = testUser();
    mockSdk = _MockIMSDKManager();
    logic = ChatLogic(imSdkManager: mockSdk, appData: appData);
    logic.conversation = c2cConversation();
    _SearchStubOverrides.status = 200;
    HttpOverrides.global = _SearchStubOverrides();
  });
  tearDown(() {
    HttpOverrides.global = null;
    Get.reset();
  });

  testWidgets('空结果：显示引导文案，无异常', (tester) async {
    await tester.pumpWidget(_wrap(SearchOverlay(controller: logic)));
    await tester.pump();
    expect(find.text('输入关键词搜索聊天记录'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('有结果：渲染列表条目，无异常', (tester) async {
    logic.searchResults.assignAll([
      makeMessage(msgId: 's1'),
      makeMessage(msgId: 's2'),
    ]);
    await tester.pumpWidget(_wrap(SearchOverlay(controller: logic)));
    // enterText 触发 onChanged（防抖窗口期显示搜索中）；手动复位 isSearching
    // 模拟「请求已完成」终态后渲染结果列表
    await tester.enterText(find.byType(TextField), 'x');
    await tester.pump();
    logic.isSearching.value = false;
    await tester.pump();
    // makeMessage content 固定 'hi'，2 条结果 → 2 个 'hi'
    expect(find.text('hi'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    // 收尾：走完防抖 Timer（桩回成功空结果，无 pending timer）
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  });

  testWidgets('searchResults 变化：ever() Worker 重渲染列表', (tester) async {
    await tester.pumpWidget(_wrap(SearchOverlay(controller: logic)));
    await tester.enterText(find.byType(TextField), 'x');
    await tester.pump();
    logic.isSearching.value = false;
    await tester.pump();
    expect(find.text('hi'), findsNothing);

    logic.searchResults.assignAll([makeMessage(msgId: 's1')]);
    await tester.pump();
    expect(find.text('hi'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  });

  testWidgets('卸载安全：dispose 释 Worker+controller 不抛', (tester) async {
    logic.searchResults.assignAll([makeMessage(msgId: 's1')]);
    await tester.pumpWidget(_wrap(SearchOverlay(controller: logic)));
    await tester.pump();
    // autofocus TextField 光标闪烁是周期动画；卸载前取消焦点停掉它，
    // 避免 widget tree disposed 时 "animation still running" 干扰断言。
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    // 模拟搜索关闭：外层 Obx 切走，SearchOverlay 卸载 → State.dispose
    // （解 ever Workers + 释放 TextEditingController）。
    await tester.pumpWidget(_wrap(const SizedBox.shrink()));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  // ==================== CH7W-005：结果不泄漏原始 JSON ====================

  testWidgets('图片消息结果显示 [图片] 摘要而非原始 JSON', (tester) async {
    logic.searchResults.assignAll([
      ChatMessage(
        clientMsgId: 'c-img',
        msgId: 's-img',
        content: jsonEncode({
          'filePath': '/tmp/a.png',
          'url': 'http://x/1.png',
        }),
        fromUserId: '1002',
        toUserId: '1001',
        type: MessageType.image.code,
        status: MessageStatus.serverReceived,
        timestamp: DateTime(2026, 8, 19, 12, 0),
        chatId: '100-1-1001-1002',
      ),
    ]);
    await tester.pumpWidget(_wrap(SearchOverlay(controller: logic)));
    await tester.enterText(find.byType(TextField), '图片');
    await tester.pump();
    logic.isSearching.value = false;
    await tester.pump();
    expect(find.text('[图片]'), findsOneWidget);
    expect(find.textContaining('filePath'), findsNothing);
    expect(find.textContaining('http://x/1.png'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  });

  // ==================== CH7W-020：搜索状态三态 ====================

  testWidgets('输入关键词后立即显示搜索中（防抖窗口期不再假「未找到」）', (tester) async {
    await tester.pumpWidget(_wrap(SearchOverlay(controller: logic)));
    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pump();
    // 300ms 防抖窗口内视为搜索中：不得提前显示「未找到相关消息」
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('未找到相关消息'), findsNothing);
    expect(tester.takeException(), isNull);
    // 收尾：走完 300ms 防抖 Timer（桩在位，无 pending timer）
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  });

  testWidgets('搜索失败显示错误文案而非静默空白', (tester) async {
    await tester.pumpWidget(_wrap(SearchOverlay(controller: logic)));
    _SearchStubOverrides.status = 500;
    await tester.enterText(find.byType(TextField), 'abc');
    // 300ms 防抖后发起请求；桩回 500 → null → searchError
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('搜索失败，请重试'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('防抖结束后空结果终态才显示「未找到相关消息」', (tester) async {
    await tester.pumpWidget(_wrap(SearchOverlay(controller: logic)));
    // enterText 触发 onChanged；手动复位 isSearching 模拟「请求已完成且空结果」终态
    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pump();
    logic.isSearching.value = false;
    await tester.pump();
    expect(find.text('未找到相关消息'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  });

  // ==================== CH7W-042：语义色令牌 ====================

  testWidgets('CH7W-042 我的消息头像底为 primarySoft（方形化后仍保留品牌语义色）',
      (tester) async {
    logic.searchResults.assignAll([
      makeMessage(msgId: 's1'),
    ]); // fromUserId==1001==我
    await tester.pumpWidget(_wrap(SearchOverlay(controller: logic)));
    await tester.enterText(find.byType(TextField), 'x');
    await tester.pump();
    logic.isSearching.value = false;
    await tester.pump();

    // CH7W-062 方形化后头像位从 CircleAvatar 变为 ClipRRect+Container，
    // 色彩契约不变：品牌语义色而非裸紫
    expect(find.byType(CircleAvatar), findsNothing,
        reason: '圆形头像是 CH7W-053 契约漏网，应已全部方形化');
    expect(
      tester.widgetList<Container>(find.byType(Container))
          .any((c) => c.color == OkColors.primarySoft),
      isTrue,
      reason: '我的消息头像底色应为品牌语义色，不是 Colors.purple[100]',
    );
    expect(tester.takeException(), isNull);
    // 收尾：走完防抖 Timer
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  });

  testWidgets('CH7W-062 头像位为方形圆角 r8', (tester) async {
    logic.searchResults.assignAll([makeMessage(msgId: 's1')]);
    await tester.pumpWidget(_wrap(SearchOverlay(controller: logic)));
    await tester.enterText(find.byType(TextField), 'x');
    await tester.pump();
    logic.isSearching.value = false;
    await tester.pump();

    final clips = tester.widgetList<ClipRRect>(find.byType(ClipRRect));
    expect(
      clips.any((c) => c.borderRadius.resolve(TextDirection.ltr) ==
          BorderRadius.circular(OkRadius.r8)),
      isTrue,
      reason: '搜索结果发送者头像位必须是方形圆角 r8（全端统一）',
    );
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  });
}
