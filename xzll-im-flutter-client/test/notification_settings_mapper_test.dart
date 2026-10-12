import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/pages/notification_settings_mapper.dart';

/// REQ-FIX-010 改动点 1/2/3：客户端字段映射纯函数单测。
/// 钉死：服务端契约字段名对齐、免打扰 null 语义、previewStyle 布尔归并。
void main() {
  group('buildSettingsUploadPayload', () {
    const state = NotificationSettingsLocalState(
      notificationEnabled: false,
      groupNotificationEnabled: false,
      c2cNotificationEnabled: true,
      doNotDisturbEnabled: true,
      dndStartTime: '23:00',
      dndEndTime: '07:30',
      previewStyle: 'none',
    );

    test('使用服务端契约字段名，旧字段名全部消失', () {
      final payload = buildSettingsUploadPayload(state);
      expect(payload.containsKey('pushEnabled'), isTrue);
      expect(payload.containsKey('groupPushEnabled'), isTrue);
      expect(payload.containsKey('c2cPushEnabled'), isTrue);
      expect(payload.containsKey('quietHoursStart'), isTrue);
      expect(payload.containsKey('quietHoursEnd'), isTrue);
      expect(payload.containsKey('showPreview'), isTrue);

      // 旧字段名必须消失（服务端 Jackson 静默忽略未知字段，旧名会导致假成功）
      expect(payload.containsKey('notificationEnabled'), isFalse);
      expect(payload.containsKey('groupNotificationEnabled'), isFalse);
      expect(payload.containsKey('c2cNotificationEnabled'), isFalse);
      expect(payload.containsKey('doNotDisturbEnabled'), isFalse);
      expect(payload.containsKey('dndStartTime'), isFalse);
      expect(payload.containsKey('dndEndTime'), isFalse);
      expect(payload.containsKey('previewStyle'), isFalse);
    });

    test('字段值透传正确', () {
      final payload = buildSettingsUploadPayload(state);
      expect(payload['pushEnabled'], isFalse);
      expect(payload['groupPushEnabled'], isFalse);
      expect(payload['c2cPushEnabled'], isTrue);
      expect(payload['quietHoursStart'], '23:00');
      expect(payload['quietHoursEnd'], '07:30');
      expect(payload['showPreview'], isFalse);
    });

    test('免打扰关闭时 quietHoursStart/End 必须为 null', () {
      final payload = buildSettingsUploadPayload(
        const NotificationSettingsLocalState(
          notificationEnabled: true,
          groupNotificationEnabled: true,
          c2cNotificationEnabled: true,
          doNotDisturbEnabled: false,
          dndStartTime: '22:00',
          dndEndTime: '08:00',
          previewStyle: 'all',
        ),
      );
      expect(payload['quietHoursStart'], isNull);
      expect(payload['quietHoursEnd'], isNull);
    });

    test('previewStyle 归并：all/title → true，none → false', () {
      NotificationSettingsLocalState withStyle(String style) =>
          NotificationSettingsLocalState(
            notificationEnabled: true,
            groupNotificationEnabled: true,
            c2cNotificationEnabled: true,
            doNotDisturbEnabled: false,
            dndStartTime: '22:00',
            dndEndTime: '08:00',
            previewStyle: style,
          );

      expect(buildSettingsUploadPayload(withStyle('all'))['showPreview'], isTrue);
      expect(
        buildSettingsUploadPayload(withStyle('title'))['showPreview'],
        isTrue,
      );
      expect(
        buildSettingsUploadPayload(withStyle('none'))['showPreview'],
        isFalse,
      );
    });
  });

  group('fromServerSettings', () {
    test('读取服务端字段名并还原本地状态', () {
      final local = fromServerSettings({
        'pushEnabled': false,
        'groupPushEnabled': false,
        'c2cPushEnabled': true,
        'quietHoursStart': '23:00',
        'quietHoursEnd': '07:30',
        'showPreview': false,
      });
      expect(local.notificationEnabled, isFalse);
      expect(local.groupNotificationEnabled, isFalse);
      expect(local.c2cNotificationEnabled, isTrue);
      // 免打扰由 quietHoursStart 非空反向推导
      expect(local.doNotDisturbEnabled, isTrue);
      expect(local.dndStartTime, '23:00');
      expect(local.dndEndTime, '07:30');
      expect(local.previewStyle, 'none');
    });

    test('quietHoursStart 为 null → 免打扰关闭 + 时间取默认值', () {
      final local = fromServerSettings({'pushEnabled': true});
      expect(local.notificationEnabled, isTrue);
      expect(local.doNotDisturbEnabled, isFalse);
      expect(local.dndStartTime, '22:00');
      expect(local.dndEndTime, '08:00');
    });

    test('showPreview=true 归并读回 all（服务端布尔无法区分 title 档）', () {
      final local = fromServerSettings({'showPreview': true});
      expect(local.previewStyle, 'all');
    });

    test('上传-读取往返一致', () {
      const state = NotificationSettingsLocalState(
        notificationEnabled: false,
        groupNotificationEnabled: false,
        c2cNotificationEnabled: true,
        doNotDisturbEnabled: true,
        dndStartTime: '23:00',
        dndEndTime: '07:30',
        previewStyle: 'none',
      );
      final roundTripped = fromServerSettings(buildSettingsUploadPayload(state));
      expect(roundTripped.notificationEnabled, state.notificationEnabled);
      expect(roundTripped.groupNotificationEnabled, state.groupNotificationEnabled);
      expect(roundTripped.c2cNotificationEnabled, state.c2cNotificationEnabled);
      expect(roundTripped.doNotDisturbEnabled, state.doNotDisturbEnabled);
      expect(roundTripped.dndStartTime, state.dndStartTime);
      expect(roundTripped.dndEndTime, state.dndEndTime);
      expect(roundTripped.previewStyle, state.previewStyle);
    });
  });
}
