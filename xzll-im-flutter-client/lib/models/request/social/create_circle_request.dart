class CreateCircleRequest {
  final String name;
  final String? icon;
  final String? description;
  final String category;

  CreateCircleRequest({
    required this.name,
    this.icon,
    this.description,
    required this.category,
  });

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'icon': icon,
      'description': description,
      'category': category,
    };
  }
}
