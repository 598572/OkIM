class SendGreetingRequest {
  final String toUserId;
  final String content;

  SendGreetingRequest({
    required this.toUserId,
    required this.content,
  });

  Map<String, dynamic> toJson() {
    return {
      'toUserId': toUserId,
      'content': content,
    };
  }
}
