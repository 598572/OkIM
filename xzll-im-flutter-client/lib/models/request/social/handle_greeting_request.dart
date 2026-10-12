class HandleGreetingRequest {
  final String greetingId;
  final int action; // 0-接受 1-忽略（与服务端 HandleGreetingAO.action 对齐）

  HandleGreetingRequest({
    required this.greetingId,
    required this.action,
  });

  /// 客户端 UI 动作串映射为服务端整数：accept → 0（接受），reject → 1（忽略）
  static int actionCodeOf(String action) => action == 'accept' ? 0 : 1;

  Map<String, dynamic> toJson() {
    return {
      'greetingId': greetingId,
      'action': action,
    };
  }
}
