import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/i18n/app_translations.dart';
import 'package:xzll_im_flutter_client/i18n/locale_controller.dart';

/// 走查12项#2（多语言切换重启不生效）回归：
/// 原实现是纯 UI 占位——只弹 toast，无持久化、无翻译资源、GetMaterialApp
/// 未接 locale。本组用例钉死：翻译映射正确、切换立即生效、选择持久化、
/// 重启（重建 controller）后恢复。
void main() {
  setUp(() {
    Get.reset();
    Get.addTranslations(AppTranslations().keys);
  });

  group('AppTranslations 映射', () {
    test('en_US：壳层文案正确翻译', () {
      Get.updateLocale(AppTranslations.enUS);
      expect('设置'.tr, 'Settings');
      expect('账号与安全'.tr, 'Account & Security');
      expect('多语言'.tr, 'Language');
      expect('退出登录'.tr, 'Log Out');
      expect('消息'.tr, 'Chats');
      expect('通讯录'.tr, 'Contacts');
      expect('发现'.tr, 'Discover');
      expect('我'.tr, 'Me');
    });

    test('zh_HK：壳层文案翻译为繁体', () {
      Get.updateLocale(AppTranslations.zhHK);
      expect('设置'.tr, '設置');
      expect('通讯录'.tr, '通訊錄');
      expect('发现'.tr, '發現');
      expect('退出登录'.tr, '退出登錄');
    });

    test('走查追加：主 Tab 页面覆盖面（通讯录/发现/我/会话列表）', () {
      Get.updateLocale(AppTranslations.enUS);
      expect('我的设备'.tr, 'My Devices');
      expect('新的朋友'.tr, 'New Friends');
      expect('朋友圈'.tr, 'Moments');
      expect('附近的人'.tr, 'People Nearby');
      expect('扫一扫'.tr, 'Scan');
      expect('暂无会话'.tr, 'No conversations yet');
      expect('发起聊天'.tr, 'Start a chat');
      Get.updateLocale(AppTranslations.zhHK);
      expect('我的设备'.tr, '我的設備');
      expect('附近的人'.tr, '附近的人');
      Get.updateLocale(AppTranslations.zhCN);
    });

    test('zh_CN 恒等 + 缺失 key 回落 key 本身（未覆盖页面保持简中）', () {
      Get.updateLocale(AppTranslations.zhCN);
      expect('设置'.tr, '设置');
      expect('未接入多语言的文案'.tr, '未接入多语言的文案');
      Get.updateLocale(AppTranslations.enUS);
      expect('未接入多语言的文案'.tr, '未接入多语言的文案');
    });
  });

  group('LocaleController 持久化', () {
    test('change 立即生效并写入 SharedPreferences', () async {
      SharedPreferences.setMockInitialValues({});
      final controller = Get.put(LocaleController());
      await controller.ensureLoaded();
      expect(controller.locale.value, AppTranslations.zhCN);

      await controller.change(AppTranslations.enUS);

      expect(controller.locale.value, AppTranslations.enUS);
      expect(Get.locale, AppTranslations.enUS);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_locale'), 'en_US');
    });

    test('重启模拟：重建 controller 后恢复已选语言', () async {
      SharedPreferences.setMockInitialValues({'app_locale': 'zh_HK'});
      Get.reset();
      final controller = Get.put(LocaleController());
      await controller.ensureLoaded();
      expect(controller.locale.value, AppTranslations.zhHK);
    });

    test('非法持久化值回落简中', () async {
      SharedPreferences.setMockInitialValues({'app_locale': 'xx_XX'});
      Get.reset();
      final controller = Get.put(LocaleController());
      await controller.ensureLoaded();
      expect(controller.locale.value, AppTranslations.zhCN);
    });

    test('displayName 按所选语言自身展示', () async {
      SharedPreferences.setMockInitialValues({});
      final controller = Get.put(LocaleController());
      await controller.ensureLoaded();
      expect(controller.displayName, '简体中文');
      await controller.change(AppTranslations.enUS);
      expect(controller.displayName, 'English');
    });
  });
}
