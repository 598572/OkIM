/// 二维码协议串构造/解析（纯函数，供「我的二维码」与「扫一扫」共用）
library;

const _userQrPrefix = 'xzllim://user/';
final _userQrRegExp = RegExp(r'^xzllim://user/([A-Za-z0-9_-]+)$');

/// 构造「我的二维码」内容：xzllim://user/{userId}
String buildUserQrPayload(String userId) => '$_userQrPrefix$userId';

/// 解析扫码内容；匹配本协议返回 userId，否则返回 null（调用方按普通文本处理）。
String? parseQrPayload(String content) {
  final match = _userQrRegExp.firstMatch(content.trim());
  return match?.group(1);
}
