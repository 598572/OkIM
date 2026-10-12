import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/screens/post/utils/moments_cover.dart';

/// PP-090：相册封面跨账号残留（与 PP-028 个性签名、okim_status 同族）。
///
/// 封面缓存的 key 固定为 `moments_cover_url`，不区分账号；而登出路径
/// （`settings_page`）只调 `appData.clearAuthState()` 清内存态，
/// 不动 SharedPreferences（`AuthTools.clearAuthState` 只在启动校验失败 / 401 时跑）。
///
/// 更重的是**内存**那一半：`_MomBannerState.initState` 只在首次
/// `Get.put` 时调 `load()`（`Get.isRegistered` 为真就直接 `Get.find`），
/// 所以 A 登出、B 同机登录后，banner 直接沿用 A 留在 Rx 里的封面——
/// **B 会一直看到 A 的封面**，连「服务端返回后纠正」都不会发生。
void main() {
  setUp(Get.reset);
  tearDown(Get.reset);

  group('PP-090 momentsCoverPrefsKey（纯函数）', () {
    test('不同账号 → 不同 key（缓存不串号）', () {
      expect(
        momentsCoverPrefsKey('1001'),
        isNot(momentsCoverPrefsKey('1002')),
      );
    });

    test('同账号 → 稳定同 key（能命中自己的缓存）', () {
      expect(momentsCoverPrefsKey('1001'), momentsCoverPrefsKey('1001'));
    });

    test('未登录/未知账号 → 退回原 key（不误挂到某个账号名下）', () {
      expect(momentsCoverPrefsKey(''), kMomentsCoverUrlKey);
    });
  });

  group('PP-090 账号切换', () {
    MomentsCoverStore putStore(String Function() uid, {void Function()? onFetch}) =>
        Get.put(MomentsCoverStore(
          userIdProvider: uid,
          fetchProfileImpl: () async {
            onFetch?.call();
            return null; // 服务端不可达：缓存是唯一来源，最能暴露串号
          },
          updateProfileImpl: (_) async => true,
        ));

    test('A 存封面后换 B 登录 → B 不得看到 A 的封面', () async {
      SharedPreferences.setMockInitialValues({});
      var uid = 'A';
      final store = putStore(() => uid);

      await store.load();
      await store.setCover('s/A-cover');
      expect(store.cover.value, 's/A-cover');

      uid = 'B'; // 换账号，banner 重新挂载
      await store.load();

      expect(
        store.cover.value,
        '',
        reason: 'PP-090：B 自己的封面是空的，就显示默认渐变——不能沿用 A 的缓存',
      );
    });

    test('切回原账号 → 秒显自己缓存过的封面（账号隔离的正向收益）', () async {
      SharedPreferences.setMockInitialValues({});
      var uid = 'A';
      final store = putStore(() => uid);

      await store.load();
      await store.setCover('s/A-cover');

      uid = 'B';
      await store.load();
      await store.setCover('s/B-cover');

      uid = 'A';
      await store.load();

      expect(store.cover.value, 's/A-cover');
    });

    test('同一账号重复 load 不重复请求服务端（保持「一次/账号」语义）', () async {
      SharedPreferences.setMockInitialValues({});
      var fetches = 0;
      final store = putStore(() => 'A', onFetch: () => fetches++);

      await store.load();
      await store.load();

      expect(fetches, 1, reason: 'banner 每次挂载都调 load，同一账号不应重复打接口');
    });
  });
}
