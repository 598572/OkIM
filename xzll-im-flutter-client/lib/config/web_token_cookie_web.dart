import 'dart:html' as html;

/// 把当前 token 写进同源 cookie（入口 nginx 将其注入为 WS 认证 header）。
/// [token] 为空或空串时跳过（避免把空值写进 cookie）。
void syncWebTokenCookie(String? token) {
  if (token == null || token.isEmpty) return;
  html.document.cookie = 'im_token=$token; path=/; SameSite=Lax';
}

/// 登出时清除 token cookie。
void clearWebTokenCookie() {
  html.document.cookie = 'im_token=; path=/; Max-Age=0';
}
