import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/domain/device_info.dart';
import 'package:xzll_im_flutter_client/screens/mine/devices/devices_controller.dart';
import 'package:xzll_im_flutter_client/screens/mine/devices/devices_view.dart';
import 'package:xzll_im_flutter_client/services/device_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../../../helpers/fake_imsdk_manager.dart';

/// NP-12：我的设备页缺原型 footer 提示（原型 S5「下线后，该设备需要重新扫码登录」，
/// 真机 device/34 实锤缺失）。客户端补文案即可；
/// 设备名型号化（需服务端字段）属 PP-031 跨端，不在本项。
class _FakeDeviceService extends DeviceService {
  @override
  Future<ApiResponse<List<DeviceInfo>>> listDevices() async =>
      ApiResponse.success(const [
        DeviceInfo(deviceTypeCode: 4, deviceType: 'Web', online: true),
      ]);

  @override
  Future<ApiResponse<void>> offline(int deviceTypeCode) async =>
      ApiResponse.success(null);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    Get.reset();
    Get.put(AppData());
    Get.put<IMSDKManager>(FakeIMSDKManager());
  });
  tearDown(() => Get.reset());

  testWidgets('设备页底部渲染「下线后需要重新扫码登录」footer', (tester) async {
    Get.put(DevicesController(service: _FakeDeviceService()));
    await tester.pumpWidget(GetMaterialApp(home: const DevicesView()));
    await tester.pumpAndSettle();

    expect(
      find.text('下线设备后，该设备需要重新扫码登录'),
      findsOneWidget,
      reason: 'NP-12：补齐原型的下线后果提示（device/34 实锤缺失）',
    );
    expect(tester.takeException(), isNull);
  });
}
