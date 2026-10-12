/// 设备信息（S5 设备列表协议：GET /api/device/list → [{deviceTypeCode, deviceType, osLabel, online, lastActiveTime}]）
class DeviceInfo {
  const DeviceInfo({
    required this.deviceTypeCode,
    this.deviceType = '',
    this.osLabel = '',
    this.online = false,
    this.lastActiveTime,
  });

  /// 设备类型代码：1-Android / 2-iOS / 3-PC（服务端约定）
  final int deviceTypeCode;

  /// 设备类型文案（服务端带；空时按 code 兜底映射）
  final String deviceType;

  /// 系统标识（如 Android 14 / iOS 17）
  final String osLabel;

  /// 是否在线
  final bool online;

  /// 最近活跃时间（服务端格式透传，暂不展示）
  final String? lastActiveTime;

  factory DeviceInfo.fromJson(Map<String, dynamic> json) {
    return DeviceInfo(
      deviceTypeCode: (json['deviceTypeCode'] as num?)?.toInt() ?? 0,
      deviceType: json['deviceType']?.toString() ?? '',
      osLabel: json['osLabel']?.toString() ?? '',
      online: json['online'] == true,
      lastActiveTime: json['lastActiveTime']?.toString(),
    );
  }

  /// 展示名：优先服务端 deviceType 文案，空则按 code 兜底映射
  String get displayName =>
      deviceType.isNotEmpty ? deviceType : deviceTypeLabel(deviceTypeCode);
}

/// 设备类型代码 → 文案映射（纯函数，可单测）：
/// 1-Android、2-iOS、3-PC，未知返回「设备」
String deviceTypeLabel(int code) {
  switch (code) {
    case 1:
      return 'Android';
    case 2:
      return 'iOS';
    case 3:
      return 'PC';
    default:
      return '设备';
  }
}
