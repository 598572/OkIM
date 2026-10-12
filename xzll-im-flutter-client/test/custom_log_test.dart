import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';

void main() {
  group('XzllLogFilter', () {
    test('release 阈值：warning/error 通过，info/debug 被过滤', () {
      final filter = XzllLogFilter(level: Level.warning);
      expect(filter.shouldLog(LogEvent(Level.warning, 'w')), isTrue);
      expect(filter.shouldLog(LogEvent(Level.error, 'e')), isTrue);
      expect(filter.shouldLog(LogEvent(Level.info, 'i')), isFalse);
      expect(filter.shouldLog(LogEvent(Level.debug, 'd')), isFalse);
    });

    test('error 永不过滤：level=error/fatal 必过', () {
      final filter = XzllLogFilter(level: Level.error);
      expect(filter.shouldLog(LogEvent(Level.error, 'e')), isTrue);
      expect(filter.shouldLog(LogEvent(Level.fatal, 'f')), isTrue);
      expect(filter.shouldLog(LogEvent(Level.warning, 'w')), isFalse);
    });
  });

  group('XzllJsonPrinter', () {
    Map<String, dynamic> decodeLine(List<String> lines) {
      expect(lines, hasLength(1));
      final line = lines.single;
      expect(line, startsWith('XZLL|'));
      expect(line.contains('\n'), isFalse, reason: '必须是单物理行');
      return jsonDecode(line.substring('XZLL|'.length)) as Map<String, dynamic>;
    }

    test('error 输出合法 JSON 单行并含 level/ts/tag/caller/msg/fields/stack', () {
      final lines = XzllJsonPrinter().log(
        LogEvent(
          Level.error,
          LogPayload(
            message: 'boom',
            tag: 'chat',
            fields: const {'chatId': 'c1'},
          ),
          stackTrace: StackTrace.current,
        ),
      );
      final json = decodeLine(lines);
      expect(json['level'], 'error');
      expect(json['tag'], 'chat');
      expect(json['msg'], 'boom');
      expect(json['fields'], {'chatId': 'c1'});
      expect(json['caller'], isA<String>());
      expect(json['caller'], isNotEmpty);
      expect(json['stack'], isNotEmpty);
      expect(json['ts'], isA<String>());
    });

    test('tag 缺省由 caller 推导', () {
      final lines = XzllJsonPrinter().log(
        LogEvent(Level.info, const LogPayload(message: 'x')),
      );
      final json = decodeLine(lines);
      expect(json['tag'], isNotEmpty);
      expect(json['caller'], contains('custom_log_test.dart'));
    });

    test('package: 路径推导 tag 用文件名而不是 package', () {
      final lines = XzllJsonPrinter().log(
        LogEvent(
          Level.info,
          const LogPayload(message: 'x'),
          stackTrace: StackTrace.fromString(
            '#0      send (package:xzll_im_flutter_client/screens/chat/chat_logic.dart:496:5)',
          ),
        ),
      );
      final json = decodeLine(lines);
      expect(json['tag'], 'chat_logic');
      expect(
        json['caller'],
        'package:xzll_im_flutter_client/screens/chat/chat_logic.dart:496',
      );
    });

    test('凭据脱敏：Bearer token / password / token 字段值', () {
      final lines = XzllJsonPrinter().log(
        LogEvent(
          Level.error,
          const LogPayload(
            message:
                'Authorization: Bearer abc.def.ghi, password=123456, "token":"xyz"',
          ),
        ),
      );
      final json = decodeLine(lines);
      expect(json['msg'], isNot(contains('abc.def.ghi')));
      expect(json['msg'], isNot(contains('123456')));
      expect(json['msg'], isNot(contains('xyz')));
      expect(json['msg'], contains('<redacted>'));
    });

    test('fields 中的凭据 key 被脱敏', () {
      final lines = XzllJsonPrinter().log(
        LogEvent(
          Level.info,
          const LogPayload(
            message: 'ok',
            fields: {'token': 'secret1', 'password': 'secret2', 'chatId': 'c1'},
          ),
        ),
      );
      final json = decodeLine(lines);
      expect(json['fields']['token'], '<redacted>');
      expect(json['fields']['password'], '<redacted>');
      expect(json['fields']['chatId'], 'c1');
    });

    test('超长 msg 截断并标记 truncated，单行仍在上限内', () {
      final lines = XzllJsonPrinter(
        maxLineLength: 1024,
      ).log(LogEvent(Level.info, LogPayload(message: 'x' * 5000)));
      final json = decodeLine(lines);
      expect(json['truncated'], isTrue);
      expect(lines.single.length, lessThanOrEqualTo(1024));
    });

    test('超大 msg 在编码前截断，单行仍在上限内且可解析', () {
      final lines = XzllJsonPrinter(
        maxLineLength: 4096,
      ).log(LogEvent(Level.info, LogPayload(message: 'x' * 200000)));
      final json = decodeLine(lines);
      expect(json['truncated'], isTrue);
      expect(json['msg'], isNot(contains('x' * 200000)));
      expect(lines.single.length, lessThanOrEqualTo(4096));
    });

    test('fields 中超大字符串也被预截断，不撑爆单行', () {
      final lines = XzllJsonPrinter(maxLineLength: 4096).log(
        LogEvent(
          Level.info,
          LogPayload(message: 'ok', fields: {'content': 'y' * 20000}),
        ),
      );
      final json = decodeLine(lines);
      final field = json['fields'] as Map<String, dynamic>;
      expect((field['content'] as String).length, lessThan(1500));
      expect(lines.single.length, lessThanOrEqualTo(4096));
    });

    test('二进制控制字符被替换为占位，不污染日志', () {
      final lines = XzllJsonPrinter().log(
        LogEvent(Level.error, LogPayload(message: '\x00\x01\x02\x1F乱码\x7F尾部')),
      );
      final json = decodeLine(lines);
      expect(json['msg'], isNot(contains('\x00')));
      expect(json['msg'], contains('[binary'));
      expect(json['msg'], contains('len='));
    });
  });

  group('顶层日志函数', () {
    test('error 接受可选 stackTrace 参数（透传 stack）', () {
      expect(() => error('test', StackTrace.current), returnsNormally);
    });

    test('error 不传 stack 兼容旧调用', () {
      expect(() => error('test'), returnsNormally);
    });

    test('error 输出 JSONL 且带 stack', () {
      final lines = <String>[];
      void listener(OutputEvent event) => lines.addAll(event.lines);
      Logger.addOutputListener(listener);
      addTearDown(() => Logger.removeOutputListener(listener));

      error('boom', StackTrace.current);
      expect(lines, isNotEmpty);
      final line = lines.firstWhere((l) => l.startsWith('XZLL|'));
      final json =
          jsonDecode(line.substring('XZLL|'.length)) as Map<String, dynamic>;
      expect(json['level'], 'error');
      expect(json['msg'], 'boom');
      expect(json['stack'], isNotEmpty);
    });

    test('info 支持 tag/fields', () {
      final lines = <String>[];
      void listener(OutputEvent event) => lines.addAll(event.lines);
      Logger.addOutputListener(listener);
      addTearDown(() => Logger.removeOutputListener(listener));

      info('hello', tag: 'api', fields: const {'statusCode': 200});
      final line = lines.firstWhere((l) => l.startsWith('XZLL|'));
      final json =
          jsonDecode(line.substring('XZLL|'.length)) as Map<String, dynamic>;
      expect(json['level'], 'info');
      expect(json['tag'], 'api');
      expect(json['fields'], {'statusCode': 200});
    });

    test('errorDetailed 支持 tag/fields', () {
      final lines = <String>[];
      void listener(OutputEvent event) => lines.addAll(event.lines);
      Logger.addOutputListener(listener);
      addTearDown(() => Logger.removeOutputListener(listener));

      errorDetailed(
        'boom',
        stackTrace: StackTrace.current,
        tag: 'chat',
        fields: const {'chatId': 'c1'},
      );
      final line = lines.firstWhere((l) => l.startsWith('XZLL|'));
      final json =
          jsonDecode(line.substring('XZLL|'.length)) as Map<String, dynamic>;
      expect(json['level'], 'error');
      expect(json['tag'], 'chat');
      expect(json['fields'], {'chatId': 'c1'});
      expect(json['stack'], isNotEmpty);
    });

    test('logPreview 短文本原样返回', () {
      expect(logPreview('hello'), 'hello');
      expect(logPreview('中文日志'), '中文日志');
    });

    test('logPreview 长文本截断并标注原始长度', () {
      final preview = logPreview('x' * 500);
      expect(preview, startsWith('xxx'));
      expect(preview, contains('[len=500]'));
      expect(preview.length, lessThan(300));
    });

    test('logPreview 二进制内容返回占位', () {
      final preview = logPreview('\x00\x01\x02\x1Fbad\x7F');
      expect(preview, contains('[binary'));
      expect(preview, isNot(contains('\x00')));
    });
  });
}
