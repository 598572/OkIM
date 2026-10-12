class CreateActivityRequest {
  final String title;
  final String? description;
  final int activityType;
  final String? location;
  final double? longitude;
  final double? latitude;
  final String activityTime;
  final int? maxMembers;

  CreateActivityRequest({
    required this.title,
    this.description,
    required this.activityType,
    this.location,
    this.longitude,
    this.latitude,
    required this.activityTime,
    this.maxMembers,
  });

  Map<String, dynamic> toJson() {
    return {
      'title': title,
      'description': description,
      'activityType': activityType,
      'location': location,
      'longitude': longitude,
      'latitude': latitude,
      'activityTime': activityTime,
      'maxMembers': maxMembers,
    };
  }
}
