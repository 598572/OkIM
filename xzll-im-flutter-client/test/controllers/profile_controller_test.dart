import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/controllers/profile_controller.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_flutter_client/services/data_base_service.dart';

/// CH7W-049：ProfileController.updateSex 的 GetX Rx 短路测试。
///
/// 根因：UserInfo.== 只比较 userId，`cur.copyWith(sex: sex)` 产生的新实例
/// userId 相同 → Rx setter 判定「相等」丢弃新值 → userInfo.value.sex 永不更新
/// （UI 靠 setState/testUserInfo 兜底掩盖）。
///
/// 通过 HttpOverrides 拦截 http.put 返回成功响应，验证 updateSex 成功后
/// `userInfo.value.sex` 确实是新值（修复前该断言失败：sex 停留在旧值）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    HttpOverrides.global = _FakeHttpOverrides();
    Get.testMode = true;
    Get.reset();
    Get.put(DataBaseService());
    Get.put(AppData());
  });

  tearDown(() {
    HttpOverrides.global = null;
    Get.reset();
  });

  test('updateSex 成功后 userInfo.value.sex 更新为新值', () async {
    final controller = ProfileController();
    controller.userInfo.value =
        UserInfo(userId: 'u1', userName: 'alice', sex: 0);

    final ok = await controller.updateSex(1);

    expect(ok, isTrue);
    expect(controller.userInfo.value?.sex, 1);
  });

  test('updateSex 失败（业务码非 1）不改本地 sex', () async {
    HttpOverrides.global = _FakeHttpOverrides(body: '{"code":0,"msg":"失败"}');
    final controller = ProfileController();
    controller.userInfo.value =
        UserInfo(userId: 'u1', userName: 'alice', sex: 0);

    final ok = await controller.updateSex(1);

    expect(ok, isFalse);
    expect(controller.userInfo.value?.sex, 0);
  });

  test('updateUserInfo 服务端返回完整数据时 userInfo.value 更新（同 Rx 短路族）',
      () async {
    final appData = Get.find<AppData>();
    appData.token.value = 'fake-token';
    final controller = ProfileController();
    controller.userInfo.value = UserInfo(
      userId: 'u1',
      userName: 'alice',
      userFullName: '旧昵称',
      sex: 0,
    );

    HttpOverrides.global = _FakeHttpOverrides(
      body:
          '{"code":1,"msg":"成功","data":{"userId":"u1","userName":"newname","userFullName":"新昵称","sex":0}}',
    );

    await controller.updateUserInfo('newname', '新昵称');

    expect(controller.userInfo.value?.userFullName, '新昵称');
  });

  test('CH7W-060 上传头像后 testUserInfo 先于 Rx 通知切到新值', () {
    final controller = ProfileController();
    controller.userInfo.value = UserInfo(
      userId: 'u1',
      userName: 'alice',
      headImage: 'old.png',
    );
    // 「我」页 me-card 渲染源是 testUserInfo（非响应式但优先），
    // 这里用 ever 模拟 Obx：Rx 通知到达那一刻读到的必须是新头像。
    String? seenAtNotify;
    final worker = ever<UserInfo?>(
      controller.userInfo,
      (_) => seenAtNotify = controller.testUserInfo?.headImage,
    );

    controller.applyUploadedAvatar('new.png');

    expect(seenAtNotify, 'new.png',
        reason: 'Rx 触发重建时 testUserInfo 必须已是新头像，否则「我」页挂旧图');
    expect(controller.testUserInfo?.headImage, 'new.png');
    expect(controller.userInfo.value?.headImage, 'new.png');
    worker.dispose();
  });
}

/// ===== HttpOverrides mock：拦截 dart:io HttpClient 返回固定响应 =====
class _FakeHttpOverrides extends HttpOverrides {
  final String _body;
  final int _statusCode;

  _FakeHttpOverrides({String? body, int statusCode = 200})
      : _body = body ?? '{"code":1,"msg":"成功","data":{}}',
        _statusCode = statusCode;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _FakeHttpClient(_body, _statusCode);
}

class _FakeHttpClient implements HttpClient {
  final String _body;
  final int _statusCode;

  _FakeHttpClient(this._body, this._statusCode);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeHttpClientRequest(_body, _statusCode);

  @override
  noSuchMethod(Invocation invocation) {
    // 未被调用的 HttpClient 成员一律兜底，不抛错。
    return invocation.isGetter ? null : null;
  }
}

class _FakeHttpClientRequest implements HttpClientRequest {
  final String _body;
  final int _statusCode;

  _FakeHttpClientRequest(this._body, this._statusCode);

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  int get contentLength => 0;

  @override
  set contentLength(int value) {}

  @override
  bool get followRedirects => false;

  @override
  set followRedirects(bool value) {}

  @override
  int get maxRedirects => 5;

  @override
  set maxRedirects(int value) {}

  @override
  bool get persistentConnection => false;

  @override
  set persistentConnection(bool value) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.drain<void>();

  @override
  Future<HttpClientResponse> close() async =>
      _FakeHttpClientResponse(_body, _statusCode);

  @override
  void write(Object? obj) {}

  @override
  noSuchMethod(Invocation invocation) {
    return invocation.isGetter ? null : null;
  }
}

class _FakeHttpHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  void forEach(void Function(String name, List<String> values) action) {
    // 声明 UTF-8，否则 http 包按默认 latin-1 解码导致中文响应乱码。
    action('content-type', ['application/json; charset=utf-8']);
  }

  @override
  List<String>? operator [](String name) {
    if (name.toLowerCase() == 'content-type') {
      return ['application/json; charset=utf-8'];
    }
    return null;
  }

  @override
  noSuchMethod(Invocation invocation) {
    if (invocation.isGetter) {
      final name = invocation.memberName;
      if (name == #contentLength || name == #expiry) return null;
      if (name == #date) return null;
    }
    return null;
  }
}

class _FakeHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  final String _body;
  final int _statusCode;

  _FakeHttpClientResponse(this._body, this._statusCode);

  @override
  int get statusCode => _statusCode;

  @override
  int get contentLength => utf8.encode(_body).length;

  @override
  HttpHeaders get headers => _FakeHttpHeaders();

  @override
  bool get isRedirect => false;

  @override
  bool get persistentConnection => false;

  @override
  String get reasonPhrase => 'OK';

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  List<RedirectInfo> get redirects => [];

  @override
  HttpConnectionInfo? get connectionInfo => null;

  @override
  List<Cookie> get cookies => [];

  @override
  Future<HttpClientResponse> redirect([
    String? method,
    Uri? url,
    bool? followLoops,
  ]) async => this;

  @override
  Future<Socket> detachSocket() async =>
      throw UnsupportedError('detachSocket not supported in test');

  @override
  X509Certificate? get certificate => null;

  @override
  X509Certificate? get peerCertificate => null;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream.fromIterable([utf8.encode(_body)]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}
