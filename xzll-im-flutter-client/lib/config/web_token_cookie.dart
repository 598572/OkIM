/// Web 端 token cookie 同步（条件导入入口）。
///
/// 背景：im-connect 的 WS 认证只读 header `token`（AuthHandler），浏览器
/// WebSocket 无法携带自定义 header。Web 端把 token 写进同源 cookie，
/// 由入口 nginx `proxy_set_header token $cookie_im_token` 注入后转发，
/// 服务端协议零改动。非 Web 平台为空实现。
library;

export 'web_token_cookie_stub.dart'
    if (dart.library.html) 'web_token_cookie_web.dart';
