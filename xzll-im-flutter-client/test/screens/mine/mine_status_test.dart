import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/controllers/profile_controller.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_flutter_client/screens/mine/mine_status.dart';
import 'package:xzll_im_flutter_client/screens/mine/mine_view.dart';
import 'package:xzll_im_flutter_client/services/data_base_service.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// s-me 状态胶囊（照稿 openStatusPicker：六状态 + 服务端持久化闭环）。
/// - 纯函数：statusToInt / statusFromInt（0-5 映射，未知兜底 0/在线）
/// - MeStatusStore：SP 缓存即时生效 + GET profile/me 服务端覆盖；
///   setStatus 乐观写本地 + PUT {userStatus} 失败回滚（参照 moments_cover 范式）
/// - mine_view 胶囊：设置状态即时生效 / 失败回滚，无红屏
class _FakeDataBaseService extends DataBaseService {
  @override
  Future<void> initDatabase({required String userId}) async {}

  @override
  Future<UserInfo?> getUserInfo(String userId) async => null;

  @override
  Future<bool> saveUserInfo(UserInfo userInfo) async => true;
}

class _FakeProfileController extends ProfileController {
  @override
  void onInit() {
    // 测试环境跳过数据库/网络加载，直接注入用户信息
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(Get.reset);
  tearDown(Get.reset);

  group('MeStatusStore 静态纯函数', () {
    test('六状态顺序照稿', () {
      expect(MeStatusStore.statuses,
          ['在线', '忙碌', '睡觉', '追剧中', '学习中', '离线']);
    });

    test('colorOf 覆盖全部状态与非法值', () {
      expect(MeStatusStore.colorOf('在线'), OkColors.primary);
      expect(MeStatusStore.colorOf('忙碌'), OkColors.danger);
      expect(MeStatusStore.colorOf('离线'), OkColors.textTertiary);
      // 非法值回退主色
      expect(MeStatusStore.colorOf('不存在的状态'), OkColors.primary);
    });

    test('sanitize：非法/空值回退「在线」', () {
      expect(MeStatusStore.sanitize(null), '在线');
      expect(MeStatusStore.sanitize(''), '在线');
      expect(MeStatusStore.sanitize('忙碌'), '忙碌');
    });
  });

  group('状态枚举 ↔ int 映射纯函数', () {
    test('statusToInt：六状态 0-5 顺序映射', () {
      expect(statusToInt('在线'), 0);
      expect(statusToInt('忙碌'), 1);
      expect(statusToInt('睡觉'), 2);
      expect(statusToInt('追剧中'), 3);
      expect(statusToInt('学习中'), 4);
      expect(statusToInt('离线'), 5);
    });

    test('statusToInt：未知状态兜底 0（在线）', () {
      expect(statusToInt('不存在的状态'), 0);
      expect(statusToInt(''), 0);
    });

    test('statusFromInt：0-5 顺序映射', () {
      expect(statusFromInt(0), '在线');
      expect(statusFromInt(1), '忙碌');
      expect(statusFromInt(2), '睡觉');
      expect(statusFromInt(3), '追剧中');
      expect(statusFromInt(4), '学习中');
      expect(statusFromInt(5), '离线');
    });

    test('statusFromInt：null/越界/负数兜底「在线」', () {
      expect(statusFromInt(null), '在线');
      expect(statusFromInt(-1), '在线');
      expect(statusFromInt(6), '在线');
      expect(statusFromInt(99), '在线');
    });

    test('statusFromProfile：服务端 profile 解析（null 兜底在线）', () {
      expect(MeStatusStore.statusFromProfile(null), '在线');
      expect(MeStatusStore.statusFromProfile({}), '在线');
      expect(MeStatusStore.statusFromProfile({'userStatus': 4}), '学习中');
      expect(MeStatusStore.statusFromProfile({'userStatus': 99}), '在线');
      expect(MeStatusStore.statusFromProfile({'userStatus': 0}), '在线');
    });
  });

  group('MeStatusStore（user-status-sync：SP 缓存 + 服务端持久化）', () {
    // 注入服务端 IO（默认实现走 http，测试环境不可用）
    MeStatusStore putStore({
      Map<String, dynamic>? serverProfile,
      bool updateOk = true,
    }) =>
        Get.put(MeStatusStore(
          fetchProfileImpl: () async => serverProfile,
          updateProfileImpl: (_) async => updateOk,
        ));

    test('默认在线；load 读 SP 缓存；setStatus 成功后新实例回读（本地闭环）',
        () async {
      SharedPreferences.setMockInitialValues({});
      final store = putStore();
      await store.load();
      expect(store.status.value, '在线');

      expect(await store.setStatus('追剧中'), isTrue);
      expect(store.status.value, '追剧中');

      // 新实例回读缓存（服务端未知态 null → 保留缓存）
      Get.reset();
      final store2 = putStore();
      await store2.load();
      expect(store2.status.value, '追剧中');
    });

    test('load 时服务端 profile 覆盖本地缓存（跨端/重装恢复）', () async {
      SharedPreferences.setMockInitialValues({MeStatusStore.prefsKey: '在线'});
      final store = putStore(serverProfile: {'userStatus': 4});
      await store.load();
      expect(store.status.value, '学习中');

      // 服务端权威值已回写 SP 缓存
      Get.reset();
      final store2 = putStore();
      await store2.load();
      expect(store2.status.value, '学习中');
    });

    test('服务端 userStatus 缺省（null）→ 兜底在线并覆盖本地非在线缓存（多端一致）',
        () async {
      SharedPreferences.setMockInitialValues({MeStatusStore.prefsKey: '忙碌'});
      final store = putStore(serverProfile: {'momentsCoverUrl': 's/x'});
      await store.load();
      expect(store.status.value, '在线');
    });

    test('setStatus 成功：PUT 收到 {userStatus}；失败回滚 previous 与缓存', () async {
      SharedPreferences.setMockInitialValues({MeStatusStore.prefsKey: '忙碌'});
      Map<String, dynamic>? sentBody;
      final store = Get.put(MeStatusStore(
        fetchProfileImpl: () async => null,
        updateProfileImpl: (body) async {
          sentBody = body;
          return true;
        },
      ));
      await store.load();
      expect(store.status.value, '忙碌');

      expect(await store.setStatus('学习中'), isTrue);
      expect(sentBody, {'userStatus': 4});
      expect(store.status.value, '学习中');

      // 新实例回读：成功值已落缓存
      Get.reset();
      final store2 = putStore();
      await store2.load();
      expect(store2.status.value, '学习中');
    });

    test('setStatus 服务端失败 → 回滚 previous（UI 与缓存一致）', () async {
      SharedPreferences.setMockInitialValues({MeStatusStore.prefsKey: '忙碌'});
      final store = putStore(updateOk: false);
      await store.load();
      expect(store.status.value, '忙碌');

      expect(await store.setStatus('离线'), isFalse);
      expect(store.status.value, '忙碌');

      // 新实例回读：失败未污染缓存
      Get.reset();
      final store2 = putStore();
      await store2.load();
      expect(store2.status.value, '忙碌');
    });

    test('setStatus 非法状态被 sanitize 兜底（写 0=在线）', () async {
      SharedPreferences.setMockInitialValues({});
      Map<String, dynamic>? sentBody;
      final store = Get.put(MeStatusStore(
        fetchProfileImpl: () async => null,
        updateProfileImpl: (body) async {
          sentBody = body;
          return true;
        },
      ));
      await store.load();

      expect(await store.setStatus('乱写'), isTrue);
      expect(sentBody, {'userStatus': 0});
      expect(store.status.value, '在线');
    });
  });

  group('mine_view 状态胶囊 widget test', () {
    Future<MeStatusStore> pumpMine(WidgetTester tester,
        {bool updateOk = true}) async {
      SharedPreferences.setMockInitialValues({});
      Get.testMode = true;
      final store = Get.put(MeStatusStore(
        fetchProfileImpl: () async => null,
        updateProfileImpl: (_) async => updateOk,
      ));
      final appData = Get.put(AppData());
      appData.user.value = User(id: 'u1', userName: '测试用户');
      Get.put<DataBaseService>(_FakeDataBaseService());
      final controller = _FakeProfileController();
      Get.put<ProfileController>(controller);
      controller.userInfo.value = const UserInfo(
        userId: 'u1',
        userName: '测试用户',
        userFullName: '测试用户',
      );
      await tester.pumpWidget(const GetMaterialApp(home: MineView()));
      await tester.pumpAndSettle();
      return store;
    }

    testWidgets('点击胶囊 → 选择「学习中」→ 即时生效 + PUT 成功，无红屏',
        (tester) async {
      final store = await pumpMine(tester);

      // 默认在线胶囊
      expect(find.text('在线'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 点胶囊 → 六状态弹窗
      await tester.tap(find.text('在线'));
      await tester.pumpAndSettle();
      expect(find.text('我的状态'), findsOneWidget);
      expect(find.text('学习中'), findsOneWidget);

      // 选择「学习中」→ 即时生效（PUT 成功）
      await tester.tap(find.text('学习中'));
      await tester.pumpAndSettle();
      expect(store.status.value, '学习中');
      expect(find.text('学习中'), findsOneWidget);
      expect(find.text('在线'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('选择状态 PUT 失败 → 回滚胶囊原状态 + 失败提示，无红屏',
        (tester) async {
      final store = await pumpMine(tester, updateOk: false);

      await tester.tap(find.text('在线'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('忙碌'));
      await tester.pumpAndSettle();

      // 回滚：胶囊仍为「在线」，弹窗已关
      expect(store.status.value, '在线');
      expect(find.text('在线'), findsOneWidget);
      expect(find.text('忙碌'), findsNothing);
      expect(find.text('状态更新失败，请重试'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
