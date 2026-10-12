import '../config/web_token_cookie.dart';
import '../constant/app_config.dart';

/// API配置
class ApiConfig {
  // 服务器地址 - 使用统一的配置源
  static String get baseUrl => '${AppConfig.baseUrl}/im-business';

  // 当前用户信息
  static String? token;
  static String? currentUserId;

  /// 设置当前用户信息
  static void setCurrentUser(String userId, String userToken) {
    currentUserId = userId;
    token = userToken;
    // Web 端同步 token cookie（入口 nginx 注入为 WS 认证 header；
    // 登录/刷新/恢复都收敛到本方法，非 Web 平台空实现零影响）
    syncWebTokenCookie(userToken);
  }
}
