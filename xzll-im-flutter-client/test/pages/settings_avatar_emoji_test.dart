import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/controllers/profile_controller.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_flutter_client/pages/settings_page.dart';
import 'package:xzll_im_flutter_client/services/data_base_service.dart';
import 'package:xzll_im_flutter_client/theme/theme_controller.dart';

/// CH7W-011：设置页个人信息头像首字符用 characters.first，
/// emoji 开头昵称不再截出半个 emoji。
void main() {
  testWidgets('emoji 开头昵称：个人信息头像渲染完整首 emoji，无异常', (tester) async {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    Get.put(AppData());
    Get.put(ThemeController());
    Get.put(DataBaseService());
    final pc = Get.put(ProfileController());

    await tester.pumpWidget(
      GetMaterialApp(home: SettingsPage()),
    );
    // onInit 异步 loadUserProfile 可能覆盖 displayUserFullName，pump 后再注入
    pc.displayUserFullName.value = '😀😀';
    pc.userInfo.value =
        UserInfo(userId: '1', userName: 'u', userFullName: '😀😀');
    await tester.pump();

    // 头像 Text 显示完整首个 emoji（修复前 substring(0,1) 截出半个）
    expect(find.text('😀'), findsOneWidget);
    expect(find.text('个人信息'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
