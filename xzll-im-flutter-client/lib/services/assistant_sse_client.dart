import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:get/get.dart' hide Response;
import 'package:xzll_im_flutter_client/config/api_config.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/assistant/assistant_models.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';

/// 个人助手 SSE 客户端（零新依赖：dio ResponseType.stream + 行解析）。
///
/// 协议（api-contract-A.md §1）：
/// - 连接即收 snapshot（服务端已保存状态+已累积文本），后续事件 seq 递增；
/// - 事件帧 = `event: <type>\n` + `data: <json>\n\n`；`: keepalive` 注释行忽略；
/// - 断开不删除任务：上层捕获流结束可重新订阅拿快照续传。
class AssistantSseClient {
  AssistantSseClient({Dio? dio, String? Function()? tokenProvider})
      : _dio = dio,
        _tokenProvider = tokenProvider;

  final Dio? _dio;
  final String? Function()? _tokenProvider;

  Dio get _effectiveDio => _dio ?? DioClient.dio;

  String? _resolveToken() {
    if (_tokenProvider != null) {
      return _tokenProvider();
    }
    try {
      return Get.find<AppData>().token.value;
    } catch (_) {
      return null;
    }
  }

  /// 订阅任务事件流。流结束（服务端终态或断开）即完成。
  Stream<AssistantEvent> subscribe(String taskId) {
    final controller = StreamController<AssistantEvent>();
    final cancelToken = CancelToken();
    _run(taskId, controller, cancelToken);
    controller.onCancel = () {
      if (!cancelToken.isCancelled) {
        cancelToken.cancel('订阅端关闭');
      }
    };
    return controller.stream;
  }

  Future<void> _run(String taskId, StreamController<AssistantEvent> controller,
      CancelToken cancelToken) async {
    try {
      final headers = <String, String>{
        'Accept': 'text/event-stream',
        'Cache-Control': 'no-cache',
      };
      final token = _resolveToken();
      if (token != null && token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }
      final response = await _effectiveDio.get<ResponseBody>(
        '${ApiConfig.baseUrl}/api/assistant/task/$taskId/events',
        options: Options(
          responseType: ResponseType.stream,
          headers: headers,
          // SSE 长连接：不能用全局 30s receiveTimeout 掐断空闲流
          receiveTimeout: const Duration(minutes: 30),
        ),
        cancelToken: cancelToken,
      );
      final body = response.data;
      if (body == null) {
        await controller.close();
        return;
      }
      final parser = AssistantSseFrameParser();
      await for (final chunk in body.stream) {
        for (final event in parser.push(utf8.decode(chunk, allowMalformed: true))) {
          controller.add(event);
        }
      }
      // 流结束：冲刷残余帧
      for (final event in parser.flush()) {
        controller.add(event);
      }
      await controller.close();
    } on DioException catch (e) {
      if (cancelToken.isCancelled) {
        await controller.close();
        return;
      }
      warning('[assistant] SSE 连接失败: ${e.message}');
      controller.addError(e);
      await controller.close();
    } catch (e) {
      warning('[assistant] SSE 解析异常: $e');
      controller.addError(e);
      await controller.close();
    }
  }

}

/// SSE 帧解析器：内部维护不完整帧缓冲，按任意 chunk 边界喂入都正确切帧。
/// 独立成公共类以便单测（ dio 层不必触网）。
class AssistantSseFrameParser {
  final StringBuffer _buffer = StringBuffer();

  /// 喂入一段文本（可能是任意切割位置），返回其中完整的帧事件。
  List<AssistantEvent> push(String chunk) {
    _buffer.write(chunk);
    final text = _buffer.toString();
    final frames = text.split('\n\n');
    final remainder = frames.removeLast();
    _buffer
      ..clear()
      ..write(remainder);
    final events = <AssistantEvent>[];
    for (final frame in frames) {
      final event = _parse(frame);
      if (event != null) {
        events.add(event);
      }
    }
    return events;
  }

  /// 流结束时冲刷残余内容。
  List<AssistantEvent> flush() {
    final events = _parse(_buffer.toString());
    _buffer.clear();
    return events == null ? const <AssistantEvent>[] : [events];
  }

  AssistantEvent? _parse(String frame) {
    String? eventType;
    final dataLines = <String>[];
    for (final rawLine in frame.split('\n')) {
      final line = rawLine.trimRight();
      if (line.isEmpty || line.startsWith(':')) {
        continue; // keepalive 注释
      }
      if (line.startsWith('event:')) {
        eventType = line.substring(6).trim();
      } else if (line.startsWith('data:')) {
        dataLines.add(line.substring(5).trim());
      }
    }
    if (eventType == null || dataLines.isEmpty) {
      return null;
    }
    return AssistantEvent.parse(eventType, dataLines.join('\n'));
  }
}
