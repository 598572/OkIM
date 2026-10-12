/// 加群申请模型（群广场审核制）：
/// - 我发出的申请（GET /join/mine）：无 userId/nickname
/// - 群主查待审列表（GET /join/requests?groupId=）：带申请人 userId/nickname
class PlazaJoinRequest {
  const PlazaJoinRequest({
    required this.requestId,
    this.groupId = '',
    this.groupName = '',
    this.userId = '',
    this.nickname = '',
    this.message = '',
    this.status = 0,
    this.createTime = '',
  });

  final String requestId;

  /// 申请状态：0-待审核 / 1-已同意 / 2-已拒绝
  final int status;

  final String groupId;
  final String groupName;

  /// 申请人（仅群主侧待审列表返回）
  final String userId;
  final String nickname;

  /// 申请留言（可空）
  final String message;
  final String createTime;

  bool get pending => status == 0;

  factory PlazaJoinRequest.fromJson(Map<String, dynamic> json) {
    return PlazaJoinRequest(
      requestId: json['requestId']?.toString() ?? '',
      groupId: json['groupId']?.toString() ?? '',
      groupName: json['groupName']?.toString() ?? '',
      userId: json['userId']?.toString() ?? '',
      nickname: json['nickname']?.toString() ?? '',
      message: json['message']?.toString() ?? '',
      status: json['status'] is int ? json['status'] : 0,
      createTime: json['createTime']?.toString() ?? '',
    );
  }
}
