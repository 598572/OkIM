import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// 群消息已读/未读详情页（feat-group-read-count，钉钉模式）。
///
/// [detail] = 服务端 `/api/chat/group/readDetail` 返回的 data：
/// {readCount, unreadCount, memberCount, readUsers:[{userId,nickname}], unreadUsers:[...]}
class MessageReadDetailPage extends StatelessWidget {
  final Map<String, dynamic> detail;
  final String msgId;

  const MessageReadDetailPage({
    super.key,
    required this.detail,
    required this.msgId,
  });

  @override
  Widget build(BuildContext context) {
    final readCount = detail['readCount'] as int? ?? 0;
    final unreadCount = detail['unreadCount'] as int? ?? 0;
    final memberCount = detail['memberCount'] as int? ?? 0;
    final readUsers = (detail['readUsers'] as List?) ?? const [];
    final unreadUsers = (detail['unreadUsers'] as List?) ?? const [];
    // 已读段头分母：服务端已把发送者从 readUsers/unreadUsers 两表排除，
    // 用 readCount+unreadCount 作总数，避免把发送者算进分母（feat-group-read-count）。
    final total = readCount + unreadCount;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          '已读 @r / 未读 @u'.trParams({'r': '$readCount', 'u': '$unreadCount'}),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          _section(
            context,
            '已读 (@r/@t)'.trParams({'r': '$readCount', 't': '$total'}),
            readUsers,
            Colors.green,
          ),
          const Divider(height: 1),
          _section(
            context,
            '未读 (@n)'.trParams({'n': '$unreadCount'}),
            unreadUsers,
            Colors.grey,
          ),
        ],
      ),
    );
  }

  Widget _section(BuildContext context, String title, List users, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ),
        for (final u in users)
          ListTile(
            leading: _avatar(context, u),
            title: Text('${u['nickname'] ?? u['userId'] ?? ''}'),
          ),
        if (users.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text('无'.tr, style: const TextStyle(color: Colors.grey)),
          ),
      ],
    );
  }

  Widget _avatar(BuildContext context, Map<String, dynamic> u) {
    final headImage = u['headImage'] as String? ?? '';
    // CH7W-065：头像影子收编 OkAvatar，尺寸归档 l(40)；
    // 原 Theme primary 纯色底改设计系统按名稳定取色彩底
    return OkAvatar(
      name: u['nickname']?.toString() ?? u['userId']?.toString() ?? '',
      imageUrl: headImage.isNotEmpty ? headImage : null,
      size: OkAvatarSize.l,
    );
  }
}
