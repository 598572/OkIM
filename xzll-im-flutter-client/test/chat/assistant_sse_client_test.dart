import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/assistant/assistant_models.dart';
import 'package:xzll_im_flutter_client/services/assistant_sse_client.dart';

/// SSE 帧解析器测试：任意 chunk 边界切帧、keepalive 忽略、坏帧容错。
void main() {
  group('AssistantSseFrameParser', () {
    test('整帧一次到达', () {
      final parser = AssistantSseFrameParser();
      final events = parser.push(
          'event: text_delta\ndata: {"seq":3,"generation":1,"delta":"你好"}\n\n');
      expect(events, hasLength(1));
      expect(events.first.type, 'text_delta');
      expect(events.first.delta, '你好');
      expect(events.first.generation, 1);
      expect(events.first.seq, 3);
    });

    test('帧被从中间切开仍能正确拼接', () {
      final parser = AssistantSseFrameParser();
      final part1 = parser.push('event: snap');
      expect(part1, isEmpty); // 不完整帧不产出
      final part2 = parser
          .push('shot\ndata: {"status":"RUNNING","streamText":"总结："}\n\n');
      expect(part2, hasLength(1));
      expect(part2.first.type, 'snapshot');
      expect(part2.first.streamText, '总结：');
    });

    test('一个 chunk 带多帧', () {
      final parser = AssistantSseFrameParser();
      final events = parser.push('event: status\ndata: {"status":"RUNNING"}\n\n'
          'event: text_delta\ndata: {"delta":"A"}\n\n'
          'event: text_delta\ndata: {"delta":"B"}\n\n');
      expect(events.map((e) => e.type).toList(),
          ['status', 'text_delta', 'text_delta']);
    });

    test('keepalive 注释与空行不产生事件', () {
      final parser = AssistantSseFrameParser();
      expect(parser.push(': keepalive\n\n'), isEmpty);
      expect(parser.push('\n\n'), isEmpty);
    });

    test('flush 冲刷无结尾双换行的残余帧', () {
      final parser = AssistantSseFrameParser();
      expect(parser.push('event: status\ndata: {"status":"SUCCEEDED"}\n'),
          isEmpty);
      final flushed = parser.flush();
      expect(flushed, hasLength(1));
      expect(flushed.first.statusValue, 'SUCCEEDED');
    });

    test('坏 JSON 帧容错不抛异常', () {
      final parser = AssistantSseFrameParser();
      final events = parser.push('event: text_delta\ndata: {broken\n\n');
      expect(events, hasLength(1));
      expect(events.first.delta, isNull);
    });
  });

  group('AssistantEvent 模型', () {
    test('result 事件提取 resultPayload', () {
      final event = AssistantEvent.parse('result', '{"seq":9,"generation":1,'
          '"result":{"summary":"结论","empty":false,'
          '"inputs":{"text_count":2,"non_text_count":1}}}');
      expect(event.resultPayload, isNotNull);
      expect(event.resultPayload!['summary'], '结论');
    });

    test('error 事件提取错误码与说明', () {
      final event = AssistantEvent.parse(
          'error', '{"code":"MODEL_TIMEOUT","message":"模型调用超时"}');
      expect(event.errorCode, 'MODEL_TIMEOUT');
      expect(event.errorMessage, '模型调用超时');
    });

    test('generation 缺省为 0', () {
      final event = AssistantEvent.parse('status', '{"status":"RUNNING"}');
      expect(event.generation, 0);
    });
  });
}
