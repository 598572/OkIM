/// 群成员可读展示名（fix-group-profile-at 批次B / REQ-FIX-003）。
///
/// 解析顺序：群昵称 nickname → 用户全称 userFullName → 账号 userName → userId → 空串。
///
/// 服务端 `ImGroupServiceImpl#getGroupMembers` 已返回 userFullName/userName/headImage，
/// 但此前群组页/成员页/@选择器只用了 `nickname ?? userId` 两档；
/// 而群昵称列 `im_group_member.nickname` 从不写入、恒为 NULL，故一路退化为 userId（账号ID）。
/// 聊天页 `chat_logic` 早已用对四档，本函数把同一套 fallback 抽成可单测的纯函数复用到群组页。
String memberDisplayName(Map<String, dynamic> member) {
  final nickname = _nonEmpty(member['nickname']);
  if (nickname != null) return nickname;
  final userFullName = _nonEmpty(member['userFullName']);
  if (userFullName != null) return userFullName;
  final userName = _nonEmpty(member['userName']);
  if (userName != null) return userName;
  return _nonEmpty(member['userId']) ?? '';
}

String? _nonEmpty(Object? v) {
  if (v == null) return null;
  final s = v.toString();
  return s.isEmpty ? null : s;
}
