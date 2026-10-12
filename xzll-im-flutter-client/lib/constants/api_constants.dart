import 'dart:convert';

import '../constant/app_config.dart';

/// API常量类
class ApiConstants {
  // 服务器基础地址 - 使用统一的配置源
  static String get baseUrl => '${AppConfig.baseUrl}/im-business';
  static String get authBaseUrl => '${AppConfig.baseUrl}/im-auth';
  static String get fileBaseUrl => '${AppConfig.baseUrl}/im-business/api/file'; // 文件服务集成在业务服务中
  static String get socialBaseUrl => '${AppConfig.baseUrl}/im-social/social';
  static String get healthBaseUrl => '${AppConfig.baseUrl}/im-social/health';

  // 认证相关API
  static String get logout => '$authBaseUrl/oauth/logout'; // POST（用户登出）
  static String get sendVerifyCode => '$authBaseUrl/verify/code/send'; // POST（发送短信验证码）
  static String get resetPasswordByPhone => '$authBaseUrl/user/reset-password-by-phone'; // POST（忘记密码：手机号+验证码重置）
  static String get changePassword => '$authBaseUrl/user/change-password'; // POST（修改密码：userId/oldPassword/newPassword 走 query 参数）
  static String get deleteAccount => '$authBaseUrl/user/delete'; // POST（注销账号）

  // 用户相关API（安全版本）
  static String get getUserProfile => '$baseUrl/api/user/profile/me'; // GET（获取当前用户信息）
  static String get updateUserProfile => '$baseUrl/api/user/profile/update'; // PUT（更新当前用户信息）
  static String get clearChatHistory => '$baseUrl/api/conversation/settings/clear'; // PUT（清空聊天记录水位，走查 7 轮）
  static String get updateUserAvatar => '$baseUrl/api/user/profile/avatar'; // PUT（更新当前用户头像）

  // 文件上传API
  static String get uploadAvatar => '$baseUrl/api/file/uploadAvatar'; // POST

  // 其他API
  static String get userBatchInfo => '$baseUrl/api/user/batchInfo'; // POST（批量获取用户信息）

  // ==================== 社交 - 圈子 ====================
  static String get circleList => '$socialBaseUrl/circle/list';
  static String get circleDetail => '$socialBaseUrl/circle/detail';
  static String get circleCreate => '$socialBaseUrl/circle/create';
  static String get circleJoin => '$socialBaseUrl/circle/join';
  static String get circleLeave => '$socialBaseUrl/circle/leave';
  static String get circleMembers => '$socialBaseUrl/circle/members';
  static String get circlePosts => '$socialBaseUrl/circle/posts';

  // ==================== 社交 - 帖子 ====================
  static String get postList => '$socialBaseUrl/post/list';
  static String get postDetail => '$socialBaseUrl/post/detail';
  static String get postPublish => '$socialBaseUrl/post/publish';
  static String get postLike => '$socialBaseUrl/post/like';
  static String get postComment => '$socialBaseUrl/post/comment';
  static String get postComments => '$socialBaseUrl/post/comments';
  static String get postDelete => '$socialBaseUrl/post';
  static String get postLikes => '$socialBaseUrl/post/likes'; // GET（点赞用户列表）

  // ==================== 社交 - 发现 ====================
  static String get nearbyUsers => '$socialBaseUrl/discovery/nearby';
  static String get reportLocation => '$socialBaseUrl/discovery/location';
  static String get recommendUsers => '$socialBaseUrl/discovery/recommend';
  static String get hotPosts => '$socialBaseUrl/discovery/hot-posts';

  // ==================== 社交 - 打招呼 ====================
  static String get greetingSend => '$socialBaseUrl/greeting/send';
  static String get greetingReceived => '$socialBaseUrl/greeting/received';
  /// 处理打招呼（服务端 @PostMapping("/handle/{id}")，id 拼进路径）
  static String greetingHandle(String greetingId) =>
      '$socialBaseUrl/greeting/handle/$greetingId';

  // ==================== 社交 - 话题 ====================
  static String get topicList => '$socialBaseUrl/topic/list';
  static String get topicDetail => '$socialBaseUrl/topic/detail';
  static String get topicHot => '$socialBaseUrl/topic/hot';

  // ==================== 社交 - 活动 ====================
  static String get activityList => '$socialBaseUrl/activity/list';
  static String get activityDetail => '$socialBaseUrl/activity/detail';
  static String get activityCreate => '$socialBaseUrl/activity/create';
  static String get activityJoin => '$socialBaseUrl/activity/join';
  static String get activityCancel => '$socialBaseUrl/activity/cancel';
  static String get activityNearby => '$socialBaseUrl/activity/nearby';

  // ==================== 社交 - 文件上传 ====================
  static String get uploadFile => '$socialBaseUrl/file/upload';
  /// 朋友圈发图上传（im-business multipart，微信级发布走它）
  static String get uploadImage => '$baseUrl/api/file/uploadImage';

  // ==================== 健康 - 用药提醒 ====================
  static String get medicationAdd => '$healthBaseUrl/medication/add';
  static String get medicationList => '$healthBaseUrl/medication/list';
  static String get medicationDetail => '$healthBaseUrl/medication/detail';
  static String get medicationUpdate => '$healthBaseUrl/medication/update';
  static String get medicationDelete => '$healthBaseUrl/medication/delete';

  // ==================== 健康 - 健康记录 ====================
  static String get healthRecordAdd => '$healthBaseUrl/record/add';
  static String get healthRecordList => '$healthBaseUrl/record/list';
  static String get healthRecordLatest => '$healthBaseUrl/record/latest';
  static String get healthRecordDelete => '$healthBaseUrl/record/delete';

  // ==================== 健康 - SOS ====================
  static String get sosTrigger => '$healthBaseUrl/sos/trigger';
  static String get sosUpdateStatus => '$healthBaseUrl/sos/status';
  static String get sosHistory => '$healthBaseUrl/sos/history';

  // ==================== 音视频通话 ====================
  static String get livekitToken => '$baseUrl/api/livekit/token'; // POST（获取LiveKit Token）
  static String get callInitiate => '$baseUrl/api/call/video/initiate'; // POST（发起通话）
  static String get callAnswer => '$baseUrl/api/call/video/answer'; // POST（接听通话）
  static String get callReject => '$baseUrl/api/call/video/reject'; // POST（拒绝通话）
  static String get callEnd => '$baseUrl/api/call/video/end'; // POST（结束通话）
  static String get callDetail => '$baseUrl/api/call/video/detail'; // GET（通话详情）
  static String get callHistory => '$baseUrl/api/call/video/history'; // GET（通话历史）

  // ==================== 音视频通话 - 群通话（feat-call-group） ====================
  static String get callInitiateGroup => '$baseUrl/api/call/video/initiate-group'; // POST（发起群通话）
  static String get callAnswerGroup => '$baseUrl/api/call/video/answer-group'; // POST（群通话接听）
  static String get callRejectGroup => '$baseUrl/api/call/video/reject-group'; // POST（群通话拒绝）
  static String get callEndGroup => '$baseUrl/api/call/video/end-group'; // POST（群通话挂断/结束）
  static String get callInviteMore => '$baseUrl/api/call/video/invite-more'; // POST（增补：通话中追加邀请）

  // ==================== 推送 ====================
  static String get pushRegister => '$baseUrl/api/push/register'; // POST（注册推送Token）
  static String get pushUnregister => '$baseUrl/api/push/unregister'; // DELETE（注销推送Token）

  // ==================== 设备管理（S5） ====================
  static String get deviceList => '$authBaseUrl/api/device/list'; // GET（全设备列表）
  static String get deviceOffline => '$authBaseUrl/api/device/offline'; // POST（单设备下线，body: {deviceTypeCode}）

  // ==================== 发现页扩展（ch7 D3/D4） ====================
  static String get checkinToday => '$baseUrl/api/checkin/today'; // GET（今日打卡状态）
  static String get checkinDo => '$baseUrl/api/checkin/do'; // POST（打卡）
  static String get checkinCancel => '$baseUrl/api/checkin/cancel'; // POST（取消今日打卡）
  static String get checkinFriendsToday => '$baseUrl/api/checkin/friends/today'; // GET（好友今日打卡数）
  static String get checkinFriendsTodayDetail => '$baseUrl/api/checkin/friends/today/detail'; // GET（好友今日打卡明细，走查 7 轮）
  static String get plazaGroups => '$baseUrl/api/plaza/groups'; // GET（推荐群列表）
  static String get plazaJoin => '$baseUrl/api/plaza/join'; // POST（提交加群申请）
  static String get plazaJoinMine => '$baseUrl/api/plaza/join/mine'; // GET（我发出的加群申请）
  static String get plazaJoinRequests => '$baseUrl/api/plaza/join/requests'; // GET（群主查待审申请，query: groupId）
  static String get plazaJoinHandle => '$baseUrl/api/plaza/join/handle'; // POST（审批：同意/拒绝）
  static String get plazaJoinPendingCount => '$baseUrl/api/plaza/join/pending-count'; // GET（我是群主的群待审总数）

  /// 拼接完整的头像URL
  ///
  /// 服务器返回的头像路径格式：`s/base64EncodedPath`
  /// 需要拼接为：`${baseUrl}/api/file/s/base64EncodedPath`
  static String getFullAvatarUrl(String? avatarPath) {
    if (avatarPath == null || avatarPath.isEmpty) {
      return '';
    }

    // 防御：上游误传 JSON 数组字符串或带引号的串（如 `["http://…"]`）时
    // 不拼前缀直接返回原值，避免再包一层造成双前缀 400
    if (avatarPath.startsWith('[') || avatarPath.contains('"')) {
      return avatarPath;
    }

    final normalizedPath = normalizeFileUrl(avatarPath);

    // 如果已经是完整URL，直接返回
    if (normalizedPath.startsWith('http://') || normalizedPath.startsWith('https://')) {
      return normalizedPath;
    }

    // 已经是网关白名单格式 s/<base64> 的原样拼接，避免二次编码
    if (normalizedPath.startsWith('s/')) {
      return '$fileBaseUrl/$normalizedPath';
    }

    // 相对路径必须走网关白名单格式 `s/<base64(相对路径)>`：
    // 直拼 /api/file/<path> 网关会返回 HTTP 200 + JSON {"code":-13}（不是图片），
    // Image.network 解码失败 → 首字母兜底（ch7 实锤）
    return '$fileBaseUrl/s/${base64Encode(utf8.encode(normalizedPath))}';
  }

  /// 规范化文件URL
  ///
  /// 修复服务端可能返回旧IP（120.46.85.43）的问题，统一替换为当前配置的服务地址。
  static String normalizeFileUrl(String? urlOrPath) {
    if (urlOrPath == null || urlOrPath.isEmpty) {
      return '';
    }

    final currentHost = Uri.parse(AppConfig.baseUrl).host;
    final normalized = urlOrPath
        .replaceAll('http://120.46.85.43', 'http://$currentHost')
        .replaceAll('https://120.46.85.43', 'http://$currentHost');

    return normalized;
  }

  /// 媒体 URL 统一解析（ch7w 走查 + CH7W-050 根修）：
  /// normalizeFileUrl 之后按输入形态分流：
  /// - 完整 http(s) URL：缺 /im-business 前缀的补全（服务端历史 fileBaseUrl 配置），其余原样。
  /// - `api/` 开头业务路径：拼 baseUrl/im-business。
  /// - 其余相对路径【必须】转网关白名单短码格式 `s/<base64(路径)>`——
  ///   直拼 `/api/file/<path>` 不在白名单内，网关返回 HTTP 200 +
  ///   JSON {"code":-13,"msg":"Not Authenticated"}（CH7W-050 双形态 curl 实锤：
  ///   同文件直拼=38 字节 JSON、短码=58KB JPEG），Image/播放器拿到 200+JSON 解码必炸。
  ///   与 getFullAvatarUrl 的头像逻辑同源，所有媒体消费点统一走本函数。
  static String resolveMediaUrl(String? urlOrPath) {
    final normalized = normalizeFileUrl(urlOrPath);
    if (normalized.isEmpty) return '';

    if (normalized.startsWith('http://') || normalized.startsWith('https://')) {
      final uri = Uri.parse(normalized);
      if (!uri.path.startsWith('/im-business/') && uri.path.startsWith('/api/')) {
        return normalized.replaceFirst('/api/', '/im-business/api/');
      }
      return normalized;
    }

    // 相对路径：去首斜杠后分流。fileBaseUrl 已含 /im-business/api/file 前缀
    final raw = normalized.startsWith('/') ? normalized.substring(1) : normalized;
    if (raw.startsWith('api/')) {
      return '${AppConfig.baseUrl}/im-business/$raw';
    }
    if (raw.startsWith('s/')) {
      return '$fileBaseUrl/$raw'; // 已是短码格式，避免二次编码
    }
    return '$fileBaseUrl/s/${base64Encode(utf8.encode(raw))}';
  }
}
