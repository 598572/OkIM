import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../../helpers/fake_imsdk_manager.dart';

/// CH7W-032 清空聊天记录独立实现（聊天页/群信息页共用）：
/// clearChatRecordsStandalone = SDK 本地 DB 清 + 服务端漫游水位，
/// 返回是否服务端成功；群信息页不再依赖 ChatLogic 实例。
void main() {
  setUp(() {
    Get.testMode = true;
    Get.reset();
    Get.put(AppData());
    Get.put<IMSDKManager>(FakeIMSDKManager());
  });

  tearDown(() => Get.reset());

  test('服务端水位写入成功 → 返回 true', () async {
    final ok = await clearChatRecordsStandalone(
      '100-2-g1',
      client: MockClient((req) async => http.Response('{"code":1}', 200)),
    );
    expect(ok, isTrue);
  });

  test('服务端返回失败 → 返回 false（本地已清，提示可重试）', () async {
    final ok = await clearChatRecordsStandalone(
      '100-2-g1',
      client: MockClient(
        (req) async => http.Response('{"code":0,"msg":"fail"}', 200),
      ),
    );
    expect(ok, isFalse);
  });

  test('服务端 HTTP 非 200 → 返回 false', () async {
    final ok = await clearChatRecordsStandalone(
      '100-2-g1',
      client: MockClient((req) async => http.Response('oops', 500)),
    );
    expect(ok, isFalse);
  });

  test('服务端请求异常 → 返回 false 不抛出', () async {
    final ok = await clearChatRecordsStandalone(
      '100-2-g1',
      client: MockClient((req) async => throw http.ClientException('网络断开')),
    );
    expect(ok, isFalse);
  });
}
