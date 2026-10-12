class Circle {
  final String id;
  final String name;
  final String? icon;
  final String? description;
  final String category;
  final String ownerId;
  final int memberCount;
  final int postCount;
  final int status;
  final String createdAt;
  final bool isJoined;

  Circle({
    required this.id,
    required this.name,
    this.icon,
    this.description,
    required this.category,
    required this.ownerId,
    this.memberCount = 0,
    this.postCount = 0,
    this.status = 1,
    this.createdAt = '',
    this.isJoined = false,
  });

  factory Circle.fromJson(Map<String, dynamic> json) {
    return Circle(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      icon: json['icon']?.toString(),
      description: json['description']?.toString(),
      category: json['category']?.toString() ?? '',
      ownerId: json['ownerId']?.toString() ?? '',
      memberCount: json['memberCount'] ?? 0,
      postCount: json['postCount'] ?? 0,
      status: json['status'] ?? 1,
      createdAt: json['createdAt']?.toString() ?? '',
      isJoined: json['isJoined'] ?? false,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'icon': icon,
      'description': description,
      'category': category,
      'ownerId': ownerId,
      'memberCount': memberCount,
      'postCount': postCount,
      'status': status,
      'createdAt': createdAt,
      'isJoined': isJoined,
    };
  }
}
