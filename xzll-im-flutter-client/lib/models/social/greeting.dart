import 'package:get/get.dart';

class Greeting {
  final String id;
  final String fromUserId;
  final String toUserId;
  final String content;
  final int status; // 0-待处理, 1-已接受, 2-已拒绝
  final String createdAt;
  final String nickname;
  final String? avatar;

  Greeting({
    required this.id,
    required this.fromUserId,
    required this.toUserId,
    required this.content,
    this.status = 0,
    this.createdAt = '',
    this.nickname = '',
    this.avatar,
  });

  /// 展示名兜底（PP-071）。
  ///
  /// 服务端补昵称前（或补全失败时）`nickname` 为空，直接渲染会是一片空白，
  /// 用户不知道是谁打的招呼、只能盲选接受/拒绝。这里给「用户+尾号」占位，
  /// 既不空白也不暴露完整内部 ID。
  String get displayName {
    final n = nickname.trim();
    if (n.isNotEmpty) return n;
    final id = fromUserId;
    if (id.isEmpty) return '用户'.tr;
    final tail = id.length <= 4 ? id : id.substring(id.length - 4);
    return '用户@id'.trParams({'id': tail});
  }

  factory Greeting.fromJson(Map<String, dynamic> json) {
    return Greeting(
      id: json['id']?.toString() ?? '',
      fromUserId: json['fromUserId']?.toString() ?? '',
      toUserId: json['toUserId']?.toString() ?? '',
      content: json['content']?.toString() ?? '',
      status: json['status'] ?? 0,
      createdAt: json['createdAt']?.toString() ?? '',
      nickname: json['nickname']?.toString() ?? '',
      avatar: json['avatar']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'fromUserId': fromUserId,
      'toUserId': toUserId,
      'content': content,
      'status': status,
      'createdAt': createdAt,
      'nickname': nickname,
      'avatar': avatar,
    };
  }
}
