import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constants/device_type.dart';
import 'package:xzll_im_flutter_client/models/domain/device_info.dart';
import 'package:xzll_im_flutter_client/services/device_service.dart';

/// 我的设备控制器（S5）：全设备列表加载 + 单设备下线（真踢线）。
class DevicesController extends GetxController {
  DevicesController({DeviceService? service})
      : _service = service ?? DeviceService();

  final DeviceService _service;

  /// 服务端返回的全部登录设备
  final RxList<DeviceInfo> devices = <DeviceInfo>[].obs;
  final RxBool isLoading = false.obs;
  final RxBool loadFailed = false.obs;

  /// 当前设备类型码（本机），用于区分「当前设备」行
  int get currentDeviceCode => DeviceType.currentDeviceType.code;

  @override
  void onInit() {
    super.onInit();
    load();
  }

  /// 加载设备列表；失败且无数据时置 loadFailed（驱动失败态 + 重试）
  Future<void> load() async {
    isLoading(true);
    loadFailed(false);
    try {
      final result = await _service.listDevices();
      if (result.success && result.data != null) {
        devices.value = result.data!;
      } else if (devices.isEmpty) {
        loadFailed(true);
      }
    } catch (_) {
      if (devices.isEmpty) loadFailed(true);
    } finally {
      isLoading(false);
    }
  }

  /// 下线指定设备（调 offline 接口踢线）；成功移除列表项并返回 true
  Future<bool> offline(DeviceInfo device) async {
    final result = await _service.offline(device.deviceTypeCode);
    if (result.success) {
      devices.removeWhere((d) => d.deviceTypeCode == device.deviceTypeCode);
      return true;
    }
    return false;
  }
}
