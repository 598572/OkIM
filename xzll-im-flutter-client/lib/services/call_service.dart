import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/models/domain/call_session.dart';
import 'package:xzll_im_flutter_client/models/domain/livekit_token_response.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/network/web_base_response_parser.dart';

/// 音视频通话 API 服务
///
/// REQ-FIX-006：所有响应先经 parseWebBaseResponse 判业务 code，
/// 不再直接读 response.data['data']（code!=1 曾静默假成功）。
/// 取数据方法失败抛异常（调用方已有 try/catch 提示）；void 信令方法
/// 失败记 error 日志（调用点存在未 await 场景，抛异常会成未捕获异步错误）。
class CallService {
  /// 获取 LiveKit Token
  static Future<LiveKitTokenResponse> getToken(
    String roomName,
    String userId,
  ) async {
    final response = await DioClient.dio.post(
      ApiConstants.livekitToken,
      queryParameters: {'roomName': roomName, 'userId': userId},
    );
    final parsed = parseWebBaseResponse(response.data);
    if (!parsed.ok) {
      throw Exception('获取通话 Token 失败: ${parsed.msg}');
    }
    return LiveKitTokenResponse.fromJson(parsed.data);
  }

  /// 发起通话
  static Future<CallSession> initiateCall(
    String calleeId,
    int mediaType,
  ) async {
    final response = await DioClient.dio.post(
      ApiConstants.callInitiate,
      data: {'calleeId': calleeId, 'mediaType': mediaType},
    );
    final parsed = parseWebBaseResponse(response.data);
    if (!parsed.ok) {
      throw Exception('发起通话失败: ${parsed.msg}');
    }
    return CallSession.fromJson(parsed.data);
  }

  /// 接听通话
  ///
  /// PP-073（2026-09-17 取证后轻量修）：返回**是否接听成功**。
  /// 原先返回 `void`，调用方无从判断——服务端拒绝（如通话不存在）时
  /// 仍会继续发出 WS 接听信令（`sendCallAnswer`），主叫可能据此以为已接通。
  ///
  /// 说明：原「假接通（仍进通话页）」的描述**不成立**——紧随的 [getToken]
  /// 失败会抛，进通话页在其后，且 `accept()` 外层 catch 会提示用户。
  /// 这里只补「调用方可判断」这一环，不改动进页流程。
  static Future<bool> answerCall(String callId) async {
    final response = await DioClient.dio.post(
      ApiConstants.callAnswer,
      queryParameters: {'callId': callId},
    );
    final parsed = parseWebBaseResponse(response.data);
    if (!parsed.ok) {
      error('[CallService] 接听通话失败: ${parsed.msg}');
      return false;
    }
    return true;
  }

  /// 拒绝通话
  static Future<void> rejectCall(String callId, {int reason = 1}) async {
    final response = await DioClient.dio.post(
      ApiConstants.callReject,
      queryParameters: {'callId': callId, 'reason': reason},
    );
    final parsed = parseWebBaseResponse(response.data);
    if (!parsed.ok) {
      error('[CallService] 拒绝通话失败: ${parsed.msg}');
    }
  }

  /// 结束通话
  static Future<void> endCall(String callId, {int duration = 0}) async {
    final response = await DioClient.dio.post(
      ApiConstants.callEnd,
      queryParameters: {'callId': callId, 'duration': duration},
    );
    final parsed = parseWebBaseResponse(response.data);
    if (!parsed.ok) {
      error('[CallService] 结束通话失败: ${parsed.msg}');
    }
  }

  /// 获取通话详情
  static Future<CallSession> getCallDetail(String callId) async {
    final response = await DioClient.dio.get(
      '${ApiConstants.callDetail}/$callId',
    );
    final parsed = parseWebBaseResponse(response.data);
    if (!parsed.ok) {
      throw Exception('获取通话详情失败: ${parsed.msg}');
    }
    return CallSession.fromJson(parsed.data);
  }

  // ==================== 群通话（feat-call-group） ====================
  // 群通话上行全走 REST，不发 WebSocket 通话信令（170 INVITE 由服务端 im-business 广播）。

  /// 发起群通话
  /// [groupId] 群ID；[memberIds] 被邀请成员ID（不含发起人）；[mediaType] 1=视频, 2=语音
  static Future<CallSession> initiateGroupCall(
    String groupId,
    List<String> memberIds,
    int mediaType,
  ) async {
    final response = await DioClient.dio.post(
      ApiConstants.callInitiateGroup,
      data: {
        'groupId': groupId,
        'memberIds': memberIds,
        'mediaType': mediaType,
      },
    );
    final parsed = parseWebBaseResponse(response.data);
    if (!parsed.ok) {
      throw Exception('发起群通话失败: ${parsed.msg}');
    }
    return CallSession.fromJson(parsed.data);
  }

  /// 接听群通话（userId 由服务端从鉴权头取）
  static Future<void> answerGroupCall(String callId) async {
    final response = await DioClient.dio.post(
      ApiConstants.callAnswerGroup,
      queryParameters: {'callId': callId},
    );
    final parsed = parseWebBaseResponse(response.data);
    if (!parsed.ok) {
      error('[CallService] 接听群通话失败: ${parsed.msg}');
    }
  }

  /// 拒绝群通话（reason：1=手动拒绝, 2=忙线）
  static Future<void> rejectGroupCall(String callId, {int reason = 1}) async {
    final response = await DioClient.dio.post(
      ApiConstants.callRejectGroup,
      queryParameters: {'callId': callId, 'reason': reason},
    );
    final parsed = parseWebBaseResponse(response.data);
    if (!parsed.ok) {
      error('[CallService] 拒绝群通话失败: ${parsed.msg}');
    }
  }

  /// 挂断/结束群通话
  /// 发起人挂断=主持人结束通话；成员挂断=本人退出，服务端聚合判全员离开。
  static Future<void> endGroupCall(String callId) async {
    final response = await DioClient.dio.post(
      ApiConstants.callEndGroup,
      queryParameters: {'callId': callId},
    );
    final parsed = parseWebBaseResponse(response.data);
    if (!parsed.ok) {
      error('[CallService] 结束群通话失败: ${parsed.msg}');
    }
  }

  /// 增补：通话中追加邀请（主持人拉人，specs「通话中追加邀请」）。
  /// 仅发起人可调；新成员接听走后续加入分支；服务端去重+人数上限校验。
  static Future<void> inviteMoreToGroupCall(
    String callId,
    List<String> memberIds,
  ) async {
    final response = await DioClient.dio.post(
      ApiConstants.callInviteMore,
      data: {'callId': callId, 'memberIds': memberIds},
    );
    final parsed = parseWebBaseResponse(response.data);
    if (!parsed.ok) {
      throw Exception('追加邀请失败: ${parsed.msg}');
    }
  }

  /// 获取通话历史
  static Future<List<CallSession>> getCallHistory({
    int page = 1,
    int pageSize = 20,
  }) async {
    final response = await DioClient.dio.get(
      ApiConstants.callHistory,
      queryParameters: {'page': page, 'pageSize': pageSize},
    );
    final parsed = parseWebBaseResponse(response.data);
    if (!parsed.ok) {
      throw Exception('获取通话历史失败: ${parsed.msg}');
    }
    final list = parsed.data is List ? parsed.data as List : <dynamic>[];
    return list.map((e) => CallSession.fromJson(e)).toList();
  }
}
