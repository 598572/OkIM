import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';
import 'package:path_provider/path_provider.dart';

/// 日志行前缀：logcat/文件里可直接 grep `XZLL|`。
const String logMarker = 'XZLL|';

/// 日志载荷：携带可选 tag 与结构化 fields，供 JSON 打印机使用。
class LogPayload {
  const LogPayload({required this.message, this.tag, this.fields});

  final String message;
  final String? tag;
  final Map<String, Object?>? fields;
}

/// 日志过滤器：按阈值放行。debug/profile 默认 debug 级，
/// release 默认 warning+error（error 永不过滤）。
class XzllLogFilter extends LogFilter {
  XzllLogFilter({Level? level}) : level = level ?? _defaultLevel();

  static Level _defaultLevel() => kReleaseMode ? Level.warning : Level.debug;

  @override
  Level? level;

  @override
  bool shouldLog(LogEvent event) => event.level >= (level ?? _defaultLevel());
}

/// 单行 JSON 日志打印机：`XZLL|{...}`，无 ANSI 色、无多行框。
///
/// 输出字段：ts/level/tag/caller/msg/fields/stack/truncated。
/// 控制台与文件各持一个实例，分别限制单条长度（默认 4096 / 65536）。
class XzllJsonPrinter extends LogPrinter {
  XzllJsonPrinter({this.maxLineLength = 4096});

  final int maxLineLength;

  @override
  List<String> log(LogEvent event) {
    final payload = event.message is LogPayload
        ? event.message as LogPayload
        : LogPayload(message: event.message?.toString() ?? '');
    final stackTrace = event.stackTrace;
    final tag = payload.tag ?? _deriveTag(stackTrace);
    final caller = _deriveCaller(stackTrace);
    final fields = _redactFields(payload.fields);
    final redactedMsg = _redactText(payload.message);
    final msg = _sanitizeText(payload.message, maxLength: maxLineLength ~/ 2);
    final msgTruncated = msg != redactedMsg;
    final stack = event.level >= Level.warning
        ? _formatStack(stackTrace ?? StackTrace.current)
        : null;

    var map = <String, Object?>{
      'ts': event.time.toIso8601String(),
      'level': event.level.name,
      'tag': tag,
      'caller': caller,
      'msg': msg,
      if (fields != null && fields.isNotEmpty) 'fields': fields,
      if (stack != null && stack.isNotEmpty) 'stack': stack,
      if (msgTruncated) 'truncated': true,
    };

    var encoded = jsonEncode(map, toEncodable: _toEncodable);
    if ('$logMarker$encoded'.length <= maxLineLength) {
      return ['$logMarker$encoded'];
    }

    // 超长：先截断 msg（保留长度提示），再丢 fields/stack，保证仍可解析。
    final budget = maxLineLength - logMarker.length - 96;
    final truncatedMsg = msg.length > budget ~/ 2
        ? '${msg.substring(0, budget ~/ 2)}...[truncated len=${msg.length}]'
        : msg;
    map = {...map, 'msg': truncatedMsg, 'truncated': true}..remove('stack');
    encoded = jsonEncode(map, toEncodable: _toEncodable);
    if ('$logMarker$encoded'.length <= maxLineLength) {
      return ['$logMarker$encoded'];
    }

    map = {
      'ts': map['ts'],
      'level': map['level'],
      'tag': map['tag'],
      'caller': map['caller'],
      'msg': truncatedMsg,
      'truncated': true,
    };
    encoded = jsonEncode(map, toEncodable: _toEncodable);
    if ('$logMarker$encoded'.length <= maxLineLength) {
      return ['$logMarker$encoded'];
    }

    // 极端兜底：物理截断（极少数场景，宁可保前缀可 grep）。
    final cut = maxLineLength > logMarker.length + 8
        ? maxLineLength - logMarker.length - 8
        : 8;
    return ['$logMarker${encoded.substring(0, cut)}...'];
  }
}

// ==================== 顶层日志 API ====================

final XzllLogFilter _filter = XzllLogFilter();

final Logger _console = Logger(
  filter: _filter,
  printer: XzllJsonPrinter(maxLineLength: 4096),
  output: ConsoleOutput(),
);

Logger? _file;
String? _logDirectoryPath;

/// 打印 info 日志；tag 缺省由调用方文件名推导。
void info(dynamic message, {String? tag, Map<String, Object?>? fields}) =>
    _log(Level.info, message, tag: tag, fields: fields);

/// 打印 debug 日志。
void debug(dynamic message, {String? tag, Map<String, Object?>? fields}) =>
    _log(Level.debug, message, tag: tag, fields: fields);

/// 打印 warning 日志。
void warning(dynamic message, {String? tag, Map<String, Object?>? fields}) =>
    _log(Level.warning, message, tag: tag, fields: fields);

/// 打印 error 日志（旧签名兼容：第二参仍为可选 StackTrace）。
void error(dynamic message, [StackTrace? stackTrace]) =>
    _log(Level.error, message, stackTrace: stackTrace);

/// 带 tag/fields 的 error 记录（Dart 不允许可选位置参数与命名参数共存，
/// 故保留 [error] 旧签名，新增本函数承载结构化上下文）。
void errorDetailed(
  dynamic message, {
  StackTrace? stackTrace,
  String? tag,
  Map<String, Object?>? fields,
}) => _log(
  Level.error,
  message,
  stackTrace: stackTrace,
  tag: tag,
  fields: fields,
);

/// 运行时调整日志级别（默认 debug 构建 debug、release warning）。
void setLogLevel(Level level) => _filter.level = level;

/// 生成适合进日志的摘要：长文本截断并标注长度，二进制内容替换为占位。
String logPreview(dynamic value, {int maxLength = 200}) {
  final s = value?.toString() ?? '';
  if (_looksLikeBinary(s)) return '[binary data len=${s.length}]';
  if (s.length > maxLength) {
    return '${s.substring(0, maxLength)}...[len=${s.length}]';
  }
  return s;
}

/// 日志文件目录（initLogging 成功后非空），供取证 adb pull。
String? get logDirectoryPath => _logDirectoryPath;

/// 初始化文件落盘：`{应用文档目录}/logs/latest.log`，1MB 轮转保留 3 份。
/// 失败仅回退控制台，不阻塞启动。
Future<void> initLogging() async {
  try {
    final docs = await getApplicationDocumentsDirectory();
    final logsDir = Directory('${docs.path}/logs');
    _logDirectoryPath = logsDir.path;
    _file = Logger(
      filter: _filter,
      printer: XzllJsonPrinter(maxLineLength: 65536),
      output: AdvancedFileOutput(
        path: logsDir.path,
        maxFileSizeKB: 1024,
        maxRotatedFilesCount: 3,
      ),
    );
  } catch (e, s) {
    // 文件日志不可用时回退控制台，不抛出。
    _console.e('initLogging 失败: $e', stackTrace: s);
  }
}

void _log(
  Level level,
  dynamic message, {
  StackTrace? stackTrace,
  String? tag,
  Map<String, Object?>? fields,
}) {
  final payload = LogPayload(
    message: message?.toString() ?? '',
    tag: tag,
    fields: fields,
  );
  // warning/error 未显式传 stack 时自动补栈，保证不丢定位信息。
  final effectiveStack =
      stackTrace ?? (level >= Level.warning ? StackTrace.current : null);
  _console.log(level, payload, stackTrace: effectiveStack);
  _file?.log(level, payload, stackTrace: effectiveStack);
}

// ==================== JSON 加工 ====================

final RegExp _bearerRegex = RegExp(
  r'(Bearer\s+)[A-Za-z0-9._~+/=-]+',
  caseSensitive: false,
);
final RegExp _quotedSecretRegex = RegExp(
  r'("(?:access_?token|refresh_?token|token|password|authorization|secret|private_?key|api_?key)"\s*:\s*")[^"]*"',
  caseSensitive: false,
);
final RegExp _bareSecretRegex = RegExp(
  r'(\b(?:access_?token|refresh_?token|token|password|authorization|secret|private_?key|api_?key)\b\s*[=:]\s*)[^\s,;"}]+',
  caseSensitive: false,
);

String _redactText(String text) => text
    .replaceAllMapped(_bearerRegex, (m) => '${m[1]}<redacted>')
    .replaceAllMapped(_quotedSecretRegex, (m) => '${m[1]}<redacted>"')
    .replaceAllMapped(_bareSecretRegex, (m) => '${m[1]}<redacted>');

/// C0 控制字符（排除 \t\n\r）或 DEL 占比过高、或大量 U+FFFD 替换符 =>
/// 判定为二进制/乱码，日志里只保留占位，不打印原文。
bool _looksLikeBinary(String s) {
  if (s.isEmpty) return false;
  var controlCount = 0;
  var replacementCount = 0;
  for (final code in s.codeUnits) {
    if (code == 0xFFFD) {
      replacementCount++;
    } else if ((code < 0x20 && code != 0x09 && code != 0x0A && code != 0x0D) ||
        code == 0x7F) {
      controlCount++;
    }
  }
  return controlCount / s.length > 0.1 || replacementCount > 10;
}

/// 日志文本净化：脱敏 → 二进制占位 → 超长预截断（避免 jsonEncode 大字符串）。
String _sanitizeText(String text, {int maxLength = 1024}) {
  final redacted = _redactText(text);
  if (_looksLikeBinary(redacted)) return '[binary data len=${redacted.length}]';
  if (redacted.length > maxLength) {
    return '${redacted.substring(0, maxLength)}...[len=${redacted.length}]';
  }
  return redacted;
}

bool _isSecretKey(String key) {
  final normalized = key.toLowerCase().replaceAll(RegExp(r'[_-]'), '');
  return normalized.contains('token') ||
      normalized.contains('password') ||
      normalized.contains('authorization') ||
      normalized.contains('secret') ||
      normalized.contains('apikey') ||
      normalized.contains('privatekey');
}

Map<String, Object?>? _redactFields(Map<String, Object?>? fields) {
  if (fields == null || fields.isEmpty) return null;
  return fields.map((key, value) {
    if (_isSecretKey(key)) return MapEntry(key, '<redacted>');
    if (value is String) return MapEntry(key, _sanitizeText(value));
    if (value is Map) {
      return MapEntry(key, _redactFields(value.cast<String, Object?>()));
    }
    if (value is List) {
      return MapEntry(
        key,
        value.map((e) => e is String ? _sanitizeText(e) : e).toList(),
      );
    }
    return MapEntry(key, value);
  });
}

Object _toEncodable(Object? value) => value.toString();

// ==================== caller/tag/stack ====================

final RegExp _frameRegex = RegExp(r'^#\d+\s+(.+?)\s+\((.+):(\d+):\d+\)$');

String _formatStack(StackTrace stackTrace) => stackTrace.toString();

String? _firstRelevantFrame(StackTrace? stackTrace) {
  final text = (stackTrace ?? StackTrace.current).toString().replaceAll(
    'file://',
    '',
  );
  for (final line in text.split('\n')) {
    final match = _frameRegex.firstMatch(line.trim());
    if (match == null) continue;
    final file = match.group(2)!;
    if (_isRelevantFrame(file)) {
      return '${file.replaceFirst(RegExp(r'^file://'), '')}:${match.group(3)}';
    }
  }
  return null;
}

bool _isRelevantFrame(String file) {
  if (file.contains('package:logger') ||
      file.contains('custom_log.dart') ||
      file.contains('package:flutter') ||
      file.contains('package:test') ||
      file.contains('package:matcher') ||
      file.startsWith('dart:')) {
    return false;
  }
  return true;
}

String _deriveCaller(StackTrace? stackTrace) =>
    _firstRelevantFrame(stackTrace) ?? 'unknown';

String _deriveTag(StackTrace? stackTrace) {
  final caller = _deriveCaller(stackTrace);
  final path = caller.replaceFirst(RegExp(r'^package:'), '');
  final file = path.split(':').first.split('/').last;
  final tag = file.replaceAll('.dart', '');
  return tag.isEmpty ? 'app' : tag;
}
