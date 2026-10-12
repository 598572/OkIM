import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/screens/greeting/greeting_controller.dart';

/// PP-013 补钉：业务错误（success=false，如会话被踢的 -23）也必须进失败态。
///
/// 实测（2026-09-20）：同端二次登录踢会话 → 网关 -23 → `_parsePageResponse`
/// 返回 `ApiResponse.error` → 旧实现 `if (result.success && ...)` 无 else 分支，
/// 既不加载数据也不置 `loadFailed` → 页面把鉴权失败渲染成「还没有收到招呼」假空态。
void main() {
  setUp(Get.reset);
  tearDown(Get.reset);

  test('首屏业务错误 → loadFailed=true（驱动失败态+重试，而非假空态）', () async {
    var calls = 0;
    final c = GreetingController(
      loadGreetingsImpl: ({int? page}) async {
        calls++;
        return ApiResponse.error('权限不足，无法访问接口');
      },
    );
    Get.put(c);
    c.onInit();
    await Future<void>.delayed(Duration.zero);

    expect(calls, 1, reason: 'onInit 应触发一次加载');
    expect(c.loadFailed.value, isTrue, reason: '业务错误必须置失败态');
    expect(c.greetings, isEmpty);
    expect(c.isLoading.value, isFalse);
  });

  test('已有数据时业务错误 → 保留旧列表，不置失败态（不打断用户）', () async {
    final c = GreetingController(
      loadGreetingsImpl: ({int? page}) async {
        if (page == 1) {
          return ApiResponse.success(const {
            'records': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'g1',
                'fromUserId': 'u1',
                'toUserId': 'me',
                'content': '你好',
              },
            ],
            'total': 1,
          });
        }
        return ApiResponse.error('网络抖动');
      },
    );
    Get.put(c);
    c.onInit();
    await Future<void>.delayed(Duration.zero);

    expect(c.greetings.length, 1);
    expect(c.loadFailed.value, isFalse, reason: '有旧数据可保留，不置失败');

    // 翻页失败：保留旧列表
    await c.loadGreetings();
    expect(c.greetings.length, 1, reason: '旧数据不被清掉');
    expect(c.loadFailed.value, isFalse);
  });

  test('成功但空页 → 假空态（loadFailed=false），与失败态区分', () async {
    final c = GreetingController(
      loadGreetingsImpl: ({page}) async =>
          ApiResponse.success(const {'records': <Map<String, dynamic>>[], 'total': 0}),
    );
    Get.put(c);
    c.onInit();
    await Future<void>.delayed(Duration.zero);

    expect(c.greetings, isEmpty);
    expect(c.loadFailed.value, isFalse, reason: '真空态不是失败');
  });
}
