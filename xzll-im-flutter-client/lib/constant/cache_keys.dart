sealed class CacheKeys {
  static const String accessTokenKey = 'access_token';
  static const String refreshTokenKey = 'refresh_token';
  static const String userInfoKey = 'user_info';
  static const String deviceTypeKey = 'device_type';
  /// 通话历史上次查看时间（毫秒），用于未接红点去重（feat-call-c2c-experience 5.2）
  static const String callLastViewedTimeKey = 'call_last_viewed_time';
}
