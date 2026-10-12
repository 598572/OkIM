import 'package:xzll_im_flutter_client/config/api_config.dart';
import 'package:xzll_im_flutter_client/network/assistant_api.dart' show AssistantApiException;
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/network/web_base_response_parser.dart';

/// 群助手开关 REST 接口（第12章 D 批：群设置页「群助手」开关）。
///
/// 复用 DioClient（自动带 token/自动刷新）与 parseWebBaseResponse（code==1），
/// 不新增第三套解析；业务失败抛 AssistantApiException（msg 已是服务端可读中文）。
/// 测试可子类化覆写 postForData/getForData（手写 Fake 注入），不在 widget 里发请求。
class AssistantGroupApi {
  /// 供测试覆写的 POST 出口（成功返回 data，业务失败抛 AssistantApiException）
  Future<dynamic> postForData(String path) async {
    final response = await DioClient.post<Map<String, dynamic>>(path);
    final parsed = parseWebBaseResponse(response.data);
    if (!parsed.ok) {
      throw AssistantApiException(parsed.msg ?? '请求失败');
    }
    return parsed.data;
  }

  /// 供测试覆写的 GET 出口
  Future<dynamic> getForData(String path) async {
    final response = await DioClient.get<Map<String, dynamic>>(path);
    final parsed = parseWebBaseResponse(response.data);
    if (!parsed.ok) {
      throw AssistantApiException(parsed.msg ?? '请求失败');
    }
    return parsed.data;
  }

  String get _base => '${ApiConfig.baseUrl}/api/assistant/task/group';

  /// 开启群助手：POST /api/assistant/task/group/{groupId}/enable
  Future<void> enable(String groupId) async {
    await postForData('$_base/$groupId/enable');
  }

  /// 关闭群助手：POST /api/assistant/task/group/{groupId}/disable
  Future<void> disable(String groupId) async {
    await postForData('$_base/$groupId/disable');
  }

  /// 查询开关状态：GET /api/assistant/task/group/{groupId}/status
  /// 服务端 data 为 `{groupId, enabled, enabledAtMs}`，取 enabled 布尔回显
  Future<bool> status(String groupId) async {
    final data = await getForData('$_base/$groupId/status');
    final enabled = (data as Map?)?['enabled'];
    return enabled == true;
  }
}
