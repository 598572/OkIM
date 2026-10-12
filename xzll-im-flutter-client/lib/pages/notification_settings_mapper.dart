// 通知设置字段映射（客户端本地状态 ⇄ 服务端契约字段）。
//
// 背景（REQ-FIX-010）：客户端历史上传/读取
// notificationEnabled/groupNotificationEnabled/c2cNotificationEnabled/
// doNotDisturbEnabled/dndStartTime/dndEndTime/previewStyle，
// 服务端 DTO（NotificationSettingsAO）字段为
// pushEnabled/groupPushEnabled/c2cPushEnabled/quietHoursStart/quietHoursEnd/
// showPreview——两端字段名 7 对 0 交集，Jackson 静默忽略未知字段，
// 导致「PUT 返回成功但什么都没存」的假成功。
//
// 本文件集中两端字段契约，纯函数、无 IO/GetX 依赖，可单测。
//
// 契约规则：
// 1. 上传/读取一律使用服务端字段名；
// 2. 免打扰关闭时 quietHoursStart/End 必须为 null（服务端以 null 隐式表达
//    免打扰关闭），读取时反向推导 doNotDisturbEnabled = (quietHoursStart != null)；
// 3. previewStyle 三档归并为服务端布尔：'all'/'title' → showPreview=true，
//    'none' → false；读回时 true 归并为 'all'（布尔无法区分 title 档）。

/// 通知设置本地状态（UI 层语义）
class NotificationSettingsLocalState {
  const NotificationSettingsLocalState({
    required this.notificationEnabled,
    required this.groupNotificationEnabled,
    required this.c2cNotificationEnabled,
    required this.doNotDisturbEnabled,
    required this.dndStartTime,
    required this.dndEndTime,
    required this.previewStyle,
  });

  /// 总通知开关
  final bool notificationEnabled;

  /// 群聊通知开关
  final bool groupNotificationEnabled;

  /// C2C（私聊）通知开关
  final bool c2cNotificationEnabled;

  /// 免打扰模式
  final bool doNotDisturbEnabled;

  /// 免打扰开始时间（HH:mm）
  final String dndStartTime;

  /// 免打扰结束时间（HH:mm）
  final String dndEndTime;

  /// 通知预览样式: 'all'=显示内容, 'title'=仅标题, 'none'=不预览
  final String previewStyle;
}

/// 本地状态 → 服务端上传 payload（字段名对齐 NotificationSettingsAO）
Map<String, dynamic> buildSettingsUploadPayload(
  NotificationSettingsLocalState state,
) {
  return {
    'pushEnabled': state.notificationEnabled,
    'groupPushEnabled': state.groupNotificationEnabled,
    'c2cPushEnabled': state.c2cNotificationEnabled,
    // 免打扰关闭必须发 null，否则服务端恒为免打扰开启
    'quietHoursStart': state.doNotDisturbEnabled ? state.dndStartTime : null,
    'quietHoursEnd': state.doNotDisturbEnabled ? state.dndEndTime : null,
    // 'title' 档无法用布尔表达，最小修复归并 true
    'showPreview': state.previewStyle != 'none',
  };
}

/// 服务端响应 → 本地状态
NotificationSettingsLocalState fromServerSettings(Map<String, dynamic> server) {
  final quietHoursStart = server['quietHoursStart'] as String?;
  return NotificationSettingsLocalState(
    notificationEnabled: server['pushEnabled'] as bool? ?? true,
    groupNotificationEnabled: server['groupPushEnabled'] as bool? ?? true,
    c2cNotificationEnabled: server['c2cPushEnabled'] as bool? ?? true,
    // 服务端以 quietHoursStart 非空隐式表达免打扰开启
    doNotDisturbEnabled: quietHoursStart != null,
    dndStartTime: quietHoursStart ?? '22:00',
    dndEndTime: server['quietHoursEnd'] as String? ?? '08:00',
    previewStyle: server['showPreview'] == false ? 'none' : 'all',
  );
}
