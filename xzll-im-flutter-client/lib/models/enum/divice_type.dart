// 设备类型枚举
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;

enum DeviceType {
  android(1, "Android"),
  ios(2, "iOS"),
  web(3, "Web"),
  desktop(4, "Desktop");

  const DeviceType(this.code, this.name);

  final int code;
  final String name;

  static DeviceType get currentDeviceType {
    // Web 端 dart:io Platform 抛 UnsupportedError，必须先判 kIsWeb
    if (kIsWeb) {
      return DeviceType.web;
    }
    if (Platform.isAndroid) {
      return DeviceType.android;
    } else if (Platform.isIOS) {
      return DeviceType.ios;
    } else {
      return DeviceType.desktop;
    }
  }
}
