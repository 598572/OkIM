class CreatePostRequest {
  final String content;
  final String? circleId;
  final int postType;
  final List<String>? mediaUrls;
  final String? voiceUrl;
  final int? voiceDuration;
  /// 可见性：0=仅好友可见(默认)/1=公开/2=仅自己可见
  final int visibility;

  CreatePostRequest({
    required this.content,
    this.circleId,
    this.postType = 0,
    this.mediaUrls,
    this.voiceUrl,
    this.voiceDuration,
    this.visibility = 0,
  });

  Map<String, dynamic> toJson() {
    return {
      'content': content,
      'circleId': circleId,
      'postType': postType,
      'mediaUrls': mediaUrls,
      'voiceUrl': voiceUrl,
      'voiceDuration': voiceDuration,
      'visibility': visibility,
    };
  }
}
