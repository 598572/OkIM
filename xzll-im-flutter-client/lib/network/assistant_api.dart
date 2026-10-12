import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/config/api_config.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/assistant/assistant_models.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/network/web_base_response_parser.dart';

/// 消息助手 REST 接口（创建/查询/取消任务）。
///
/// 复用 DioClient（自动带 token/自动刷新）与 parseWebBaseResponse（code==1），
/// 不新增第三套解析。测试可子类化覆写请求方法。
class AssistantApi {
  /// 供测试覆写的 POST 出口
  Future<dynamic> postForData(String path, Map<String, dynamic> body) async {
    final response = await DioClient.post<Map<String, dynamic>>(
      path,
      data: body,
    );
    final parsed = parseWebBaseResponse(response.data);
    if (!parsed.ok) {
      throw AssistantApiException(parsed.msg ?? '请求失败');
    }
    return parsed.data;
  }

  Future<dynamic> getForData(String path) async {
    final response = await DioClient.get<Map<String, dynamic>>(path);
    final parsed = parseWebBaseResponse(response.data);
    if (!parsed.ok) {
      throw AssistantApiException(parsed.msg ?? '请求失败');
    }
    return parsed.data;
  }

  String get _base => '${ApiConfig.baseUrl}/api/assistant/task';

  /// 创建任务。clientRequestId 为客户端幂等键：超时重试复用同键不新建任务。
  /// M3：scope='ALL' 为跨会话聚合问答（chatId 置空），默认单会话。
  Future<AssistantTaskInfo> createTask({
    required String clientRequestId,
    required String chatId,
    String taskType = 'SUMMARY',
    required int rangeStartMs,
    required int rangeEndMs,
    String? question,
    List<Map<String, dynamic>>? history,
    String? scope,
  }) async {
    final data = await postForData(_base, {
      'clientRequestId': clientRequestId,
      'chatId': chatId,
      if (scope != null) 'scope': scope,
      'taskType': taskType,
      if (question != null) 'question': question,
      if (history != null) 'history': history,
      'rangeStartMs': rangeStartMs,
      'rangeEndMs': rangeEndMs,
    });
    return AssistantTaskInfo.fromMap((data as Map).cast<String, dynamic>());
  }

  Future<AssistantTaskInfo> getTask(String taskId) async {
    final data = await getForData('$_base/$taskId');
    return AssistantTaskInfo.fromMap((data as Map).cast<String, dynamic>());
  }

  Future<AssistantTaskInfo> cancelTask(String taskId) async {
    final data = await postForData('$_base/$taskId/cancel', {});
    return AssistantTaskInfo.fromMap((data as Map).cast<String, dynamic>());
  }

  /// C 批：确认保存待办候选（幂等：同任务同草稿重复确认返回已有记录）
  Future<Map<String, dynamic>> confirmTodo({
    required String taskId,
    required String draftId,
    required String item,
    String? evidenceMsgId,
    String? ownerEvidence,
    int? deadlineMs,
  }) async {
    final data = await postForData('$_base/todo/confirm', {
      'taskId': taskId,
      'draftId': draftId,
      'item': item,
      if (evidenceMsgId != null) 'evidenceMsgId': evidenceMsgId,
      if (ownerEvidence != null) 'ownerEvidence': ownerEvidence,
      if (deadlineMs != null) 'deadlineMs': deadlineMs,
    });
    return (data as Map).cast<String, dynamic>();
  }

  /// C 批：个人待办列表（仅本人）
  Future<List<Map<String, dynamic>>> listTodos({String? status}) async {
    final data = await getForData('$_base/todo/list'
        '${status != null && status.isNotEmpty ? '?status=$status' : ''}');
    final todos = (data as Map)['todos'];
    return todos is List
        ? todos.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList()
        : [];
  }

  /// M1-c：待办状态变更/编辑（action: DONE=完成 / CANCELLED=忽略 /
  /// REOPEN=撤销回待办 / EDIT=编辑事项文本，item 仅 EDIT 需要）
  Future<Map<String, dynamic>> updateTodo({
    required String todoId,
    required String action,
    String? item,
  }) async {
    final data = await postForData('$_base/todo/update', {
      'todoId': todoId,
      'action': action,
      if (item != null) 'item': item,
    });
    return (data as Map).cast<String, dynamic>();
  }

  /// E-UX：本人助手历史（仅 SUCCEEDED，时间倒序）——面板打开即铺出之前的问答与总结
  Future<List<Map<String, dynamic>>> listHistory({String? chatId, int limit = 30}) async {
    final qs = <String>[
      if (chatId != null && chatId.isNotEmpty) 'chatId=$chatId',
      'limit=$limit',
    ].join('&');
    final data = await getForData('$_base/history?$qs');
    if (data is List) {
      return data.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    }
    return [];
  }
}

/// 助手接口业务失败（msg 已是可读中文提示）
class AssistantApiException implements Exception {
  AssistantApiException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// 范围档位（A 批面板用预设，避免用户手填时间戳）
class AssistantRange {
  const AssistantRange(this.label, this.startMs, this.endMs);
  final String label;

  /// 起点绝对时间戳（毫秒）
  final int startMs;

  /// 终点绝对时间戳（毫秒）
  final int endMs;

  static List<AssistantRange> presets() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final hour = 3600 * 1000;
    return [
      AssistantRange('近1小时'.tr, now - hour, now),
      AssistantRange('近24小时'.tr, now - 24 * hour, now),
      AssistantRange('近3天'.tr, now - 3 * 24 * hour, now),
      AssistantRange('近7天'.tr, now - 7 * 24 * hour, now),
    ];
  }
}

/// 统一日志出口（跟随项目 custom_log 通道）
void logAssistant(String message) {
  info('[assistant] $message');
}
