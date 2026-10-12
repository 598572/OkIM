class Topic {
  final String id;
  final String name;
  final String? description;
  final int postCount;
  final int status;
  final String createdAt;

  Topic({
    required this.id,
    required this.name,
    this.description,
    this.postCount = 0,
    this.status = 1,
    this.createdAt = '',
  });

  factory Topic.fromJson(Map<String, dynamic> json) {
    return Topic(
      id: json['id']?.toString() ?? '',
      // PP-008：服务端 SocialTopic 字段是 title，客户端读 name 导致话题名恒空白。
      // name 优先（老数据兼容），缺失时读 title；两者皆无保持空串不抛异常。
      name: (json['name'] ?? json['title'])?.toString() ?? '',
      description: json['description']?.toString(),
      postCount: json['postCount'] ?? 0,
      status: json['status'] ?? 1,
      createdAt: json['createdAt']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'description': description,
      'postCount': postCount,
      'status': status,
      'createdAt': createdAt,
    };
  }
}
