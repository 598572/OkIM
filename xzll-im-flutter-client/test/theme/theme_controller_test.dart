import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/theme/theme_controller.dart';

/// 换肤 D5 底座测试（分片 0）：
/// 气泡皮肤 skin（green/blue/purple/dark）+ 聊天背景 bg（def/mint/sand/mist）
/// 色值对齐设计稿 DECO_SKINS；持久化 key `okim_deco`（JSON {skin, bg}）。
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
  });

  tearDown(() {
    Get.reset();
  });

  Future<ThemeController> createController() async {
    final c = Get.put(ThemeController());
    // 等 onInit 内的异步读回（_loadTheme/_loadDeco）完成
    await Future<void>.delayed(Duration.zero);
    return c;
  }

  group('默认状态', () {
    test('无持久化 → skin=green / bg=def / 气泡 #95EC69 深字 / 背景 #EDEDED', () async {
      final c = await createController();
      expect(c.skin.value, BubbleSkin.green);
      expect(c.bg.value, ChatBg.def);
      expect(c.sentBubbleColor, const Color(0xFF95EC69));
      expect(c.sentBubbleTextColor, OkColors.textPrimary);
      expect(c.chatBackgroundColor, const Color(0xFFEDEDED));
    });
  });

  group('气泡皮肤（DECO_SKINS）', () {
    test('blue/purple/dark 色值 + dark 皮肤白字', () async {
      final c = await createController();

      c.setSkin(BubbleSkin.blue);
      expect(c.sentBubbleColor, const Color(0xFFB8DBFF));
      expect(c.sentBubbleTextColor, OkColors.textPrimary);

      c.setSkin(BubbleSkin.purple);
      expect(c.sentBubbleColor, const Color(0xFFE4D6F5));
      expect(c.sentBubbleTextColor, OkColors.textPrimary);

      c.setSkin(BubbleSkin.dark);
      expect(c.sentBubbleColor, const Color(0xFF3A3A4A));
      expect(c.sentBubbleTextColor, Colors.white); // 深色皮肤配白字

      c.setSkin(BubbleSkin.green);
      expect(c.sentBubbleColor, const Color(0xFF95EC69));
    });
  });

  group('聊天背景', () {
    test('mint/sand/mist 色值 + 回 def', () async {
      final c = await createController();

      c.setBg(ChatBg.mint);
      expect(c.chatBackgroundColor, const Color(0xFFE4F2E9));
      c.setBg(ChatBg.sand);
      expect(c.chatBackgroundColor, const Color(0xFFF2EBDD));
      c.setBg(ChatBg.mist);
      expect(c.chatBackgroundColor, const Color(0xFFE6EEF5));
      c.setBg(ChatBg.def);
      expect(c.chatBackgroundColor, const Color(0xFFEDEDED));
    });
  });

  group('持久化 okim_deco', () {
    test('setSkin/setBg 写入 JSON，重建 Controller 读回', () async {
      final c = await createController();
      c.setSkin(BubbleSkin.purple);
      c.setBg(ChatBg.sand);
      await Future<void>.delayed(Duration.zero); // 等持久化写盘

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('okim_deco');
      expect(raw, isNotNull);
      final map = jsonDecode(raw!) as Map<String, dynamic>;
      expect(map['skin'], 'purple');
      expect(map['bg'], 'sand');

      // 模拟重启：删掉旧实例重新注册，onInit 从 SharedPreferences 读回
      Get.delete<ThemeController>();
      final c2 = Get.put(ThemeController());
      await Future<void>.delayed(Duration.zero);
      expect(c2.skin.value, BubbleSkin.purple);
      expect(c2.bg.value, ChatBg.sand);
      expect(c2.sentBubbleColor, const Color(0xFFE4D6F5));
      expect(c2.chatBackgroundColor, const Color(0xFFF2EBDD));
    });

    test('持久化 JSON 损坏/缺字段 → 回退默认 skin=green/bg=def', () async {
      SharedPreferences.setMockInitialValues({'okim_deco': 'not-json'});
      final c = await createController();
      expect(c.skin.value, BubbleSkin.green);
      expect(c.bg.value, ChatBg.def);

      SharedPreferences.setMockInitialValues({
        'okim_deco': jsonEncode({'skin': 'gold', 'bg': 'ocean'}),
      });
      final c2 = await createController();
      expect(c2.skin.value, BubbleSkin.green);
      expect(c2.bg.value, ChatBg.def);
    });
  });
}
