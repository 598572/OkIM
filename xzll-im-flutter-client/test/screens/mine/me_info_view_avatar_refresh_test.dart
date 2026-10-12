import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/controllers/profile_controller.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_flutter_client/screens/mine/me_info/me_info_view.dart';
import 'package:xzll_im_flutter_client/services/data_base_service.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// CH7W-060 第二实例：个人信息页上传头像后不即时刷新，必须重进。
///
/// 根因：me_info_view 的 Obx 渲染源写的是
///   `controller.testUserInfo ?? controller.userInfo.value`
/// testUserInfo 非响应式且从首页起非空 → `??` 短路使 `userInfo.value`
/// 在整个页面生命周期从未被读取 → Obx 惰性订阅机制下根本没注册到
/// userInfo 上（只挂了 displayUserFullName）。上传成功后控制器发出的
/// 全部是 userInfo 通知，无人接收 → 页面零重建，旧头像挂到重进。
///
/// 对照：「我」页 me-card 所在 Obx 因状态计算无条件读了
/// userInfo.value（mine_view.dart）而被动订阅上，所以同步修复对它生效。
///
/// 测试策略：预先同步种好两份用户信息（模拟初始化完成后的常态），
/// 泵出页面首帧确认渲染旧头像，再直接调用 applyUploadedAvatar
/// （头像上传成功后的统一入口），断言**不重进页面** UI 就切到新头像。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    HttpOverrides.global = _FakeHttpOverrides();
    Get.testMode = true;
    Get.reset();
    Get.put(DataBaseService());
    // 种一个带头像的全局用户：loadUserProfile 任一分支兜底都会落到
    // currentUser.avatar('old.png')，与本测试种子一致，消除异步时序噪声。
    final appData = Get.put(AppData());
    appData.user.value = User(
      id: 'u1',
      userName: 'alice',
      phone: '',
      sex: -1,
      avatar: 'old.png',
      createTime: null,
    );
    Get.put(ProfileController());
  });

  tearDown(() {
    HttpOverrides.global = null;
    Get.reset();
  });

  // CH7W-065：头像统一走 OkAvatar（CachedNetworkImage 渲染路径），
  // 锚点从 Container+DecorationImage 装饰改为读 OkAvatar.imageUrl——
  // Obx 不重建则 widget 参数保持旧值，语义与旧锚点等价。
  String avatarUrl(WidgetTester tester) {
    final avatars = tester.widgetList<OkAvatar>(find.byType(OkAvatar));
    return avatars.first.imageUrl!;
  }

  testWidgets('CH7W-060B 上传头像成功后个人信息页免重进即时换新头像',
      (tester) async {
    final controller = Get.find<ProfileController>();
    // 模拟「个人资料已加载完成」的常态：两份镜像都是旧头像，
    // testUserInfo 非空（这正是生产中触发 ?? 短路的条件）。
    final oldUser =
        UserInfo(userId: 'u1', userName: 'alice', headImage: 'old.png');
    controller.userInfo.value = oldUser;
    controller.testUserInfo = oldUser;

    await tester.pumpWidget(const GetMaterialApp(home: MeInfoView()));
    await tester.pump();
    await tester.pump();

    // 首帧锚点：确实在渲染旧头像（保证测试测的是这个 cell）。
    expect(avatarUrl(tester), 'old.png');

    // 头像上传成功后的统一数据入口（uploadAvatar 成功分支调用）。
    controller.applyUploadedAvatar('new.png');
    await tester.pump();

    // 不退出、不重进页面，Obx 必须因 userInfo 订阅被触发并读到新头像。
    expect(
      avatarUrl(tester),
      'new.png',
      reason: '个人信息页 Obx 必须订阅 userInfo；'
          '若 `testUserInfo ??` 短路挡住了订阅，页面将停留在旧头像直到重进',
    );
  });
}

class _FakeHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _FakeHttpClient();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 1x1 透明 PNG：头像请求返回合法图片字节，避免解码报错污染测试。
const String _kTinyPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

class _FakeHttpClient implements HttpClient {
  // NetworkImage 底层走 getUrl（不是 openUrl），必须两个都实现。
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _FakeHttpClientRequest(url);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeHttpClientRequest(url);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    return invocation.isGetter ? null : null;
  }
}

class _FakeHttpClientRequest implements HttpClientRequest {
  _FakeHttpClientRequest(this.uri);

  final Uri uri;

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  Future<HttpClientResponse> close() async => _FakeHttpClientResponse(uri);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    return invocation.isGetter ? null : null;
  }
}

class _FakeHttpHeaders implements HttpHeaders {
  @override
  void forEach(void Function(String name, List<String> values) action) {
    action('content-type', ['application/json; charset=utf-8']);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _FakeHttpClientResponse(Uri uri)
      : _bytes = uri.path.endsWith('.png')
            ? base64Decode(_kTinyPngBase64)
            : utf8.encode(_jsonBody);

  static const String _jsonBody = '{"code":1,"msg":"成功","data":{}}';
  final List<int> _bytes;

  @override
  int get statusCode => 200;

  @override
  int get contentLength => _bytes.length;

  @override
  HttpHeaders get headers => _FakeHttpHeaders();

  @override
  bool get isRedirect => false;

  @override
  List<RedirectInfo> get redirects => [];

  @override
  String get reasonPhrase => 'OK';

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  X509Certificate? get certificate => null;

  @override
  HttpConnectionInfo? get connectionInfo => null;

  @override
  List<Cookie> get cookies => [];

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream.fromIterable([_bytes]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
