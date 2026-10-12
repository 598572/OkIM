import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/domain/device_info.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/mine/devices/devices_controller.dart';
import 'package:xzll_im_flutter_client/screens/mine/devices/devices_view.dart';
import 'package:xzll_im_flutter_client/services/device_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../../../helpers/fake_imsdk_manager.dart';

/// 可控桩服务（注入控制器，避免真实网络）
class _FakeDeviceService extends DeviceService {
  _FakeDeviceService({this.devices = const []});

  List<DeviceInfo> devices;
  int offlineCalls = 0;

  @override
  Future<ApiResponse<List<DeviceInfo>>> listDevices() async {
    return ApiResponse.success(devices);
  }

  @override
  Future<ApiResponse<void>> offline(int deviceTypeCode) async {
    offlineCalls++;
    return ApiResponse.success(null);
  }
}

/// s-devices 我的设备（S5 微信级）：服务端设备列表 + 当前/其他设备分组 +
/// 在线胶囊 + 单设备下线（当前=登出链路，其他=offline 接口真踢线）。
void main() {
  // 测试宿主为 macOS：DeviceType.currentDeviceType = web（code 4）
  const current = DeviceInfo(deviceTypeCode: 4, deviceType: 'Web', online: true);
  const otherAndroid = DeviceInfo(
      deviceTypeCode: 1,
      deviceType: 'Android',
      osLabel: 'Android 14',
      online: false);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    Get.reset();
    Get.put(AppData());
    Get.put<IMSDKManager>(FakeIMSDKManager());
  });

  tearDown(() {
    Get.reset();
  });

  Future<void> pumpDevices(WidgetTester tester, DeviceService service) async {
    Get.put(DevicesController(service: service));
    await tester.pumpWidget(GetMaterialApp(
      getPages: [
        GetPage(
            name: RouterName.login,
            page: () => const SizedBox(child: Text('login-page'))),
      ],
      home: const DevicesView(),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('渲染当前设备（在线绿胶囊）+ 其他设备（离线态）+ 空态，无红屏', (tester) async {
    await pumpDevices(tester, _FakeDeviceService(devices: [current, otherAndroid]));

    expect(tester.takeException(), isNull);
    expect(find.text('当前设备'), findsOneWidget);
    expect(find.text('其他设备'), findsOneWidget);
    // 当前设备：名称 + 在线胶囊
    expect(find.text('Web'), findsOneWidget);
    expect(find.text('在线'), findsOneWidget);
    expect(find.textContaining('当前设备 ·'), findsOneWidget);
    // 其他设备：Android 离线
    expect(find.text('Android'), findsOneWidget);
    expect(find.text('离线'), findsOneWidget);
    expect(find.text('Android 14'), findsOneWidget);
    // 下线按钮：每台一个
    expect(find.text('下线'), findsNWidgets(2));
  });

  testWidgets('服务端无其他设备：空态「暂无其他设备」', (tester) async {
    await pumpDevices(tester, _FakeDeviceService(devices: [current]));

    expect(tester.takeException(), isNull);
    expect(find.text('暂无其他设备'), findsOneWidget);
    expect(find.text('Web'), findsOneWidget);
  });

  testWidgets('当前设备下线 → 确认后走登出链路（断 WS + 清状态 + 回登录页）', (tester) async {
    await pumpDevices(tester, _FakeDeviceService(devices: [current, otherAndroid]));

    // 第一台（当前设备）的下线按钮
    await tester.tap(find.text('下线').first);
    await tester.pumpAndSettle();
    // 确认弹窗（okLabel 退出登录）
    expect(find.text('下线当前设备'), findsOneWidget);
    await tester.tap(find.text('退出登录'));
    await tester.pump(); // HTTP
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    final manager = Get.find<IMSDKManager>() as FakeIMSDKManager;
    expect(manager.disconnectCalls, 1, reason: '下线当前设备必须断开 WS');
    expect(find.text('login-page'), findsOneWidget);
  });

  testWidgets('其他设备下线 → 确认后调 offline 接口 + 行移除 + toast', (tester) async {
    final service = _FakeDeviceService(devices: [current, otherAndroid]);
    await pumpDevices(tester, service);

    // 第二台（Android）的下线按钮
    await tester.tap(find.text('下线').last);
    await tester.pumpAndSettle();
    // 确认弹窗（okLabel 下线）
    expect(find.text('下线该设备'), findsOneWidget);
    await tester.tap(find.descendant(
        of: find.byType(Dialog), matching: find.text('下线')));
    await tester.pumpAndSettle();

    expect(service.offlineCalls, 1, reason: '必须调用 offline 接口真踢线');
    expect(find.text('Android'), findsNothing, reason: '下线后行移除');
    expect(find.text('已下线「Android」'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设备列表加载失败：失败态 + 重试', (tester) async {
    final service = _FailingService();
    Get.put(DevicesController(service: service));
    await tester.pumpWidget(const GetMaterialApp(home: DevicesView()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('设备列表加载失败'), findsOneWidget);

    service.ok = true;
    await tester.tap(find.text('重新加载'));
    await tester.pumpAndSettle();
    expect(find.text('暂无其他设备'), findsOneWidget);
  });
}

class _FailingService extends DeviceService {
  bool ok = false;

  @override
  Future<ApiResponse<List<DeviceInfo>>> listDevices() async {
    if (ok) {
      return ApiResponse.success(const [
        DeviceInfo(deviceTypeCode: 4, deviceType: 'Web', online: true),
      ]);
    }
    return ApiResponse.error('获取设备列表失败');
  }
}
