import 'package:flutter/foundation.dart';
import 'package:meta/meta.dart';

/// XZLL IM SDK 日志工具
class XZLLLogger {
  static bool _enable = false;

  /// 测试用：接管日志输出（为 null 时走 print）。
  @visibleForTesting
  static void Function(String line)? testSink;

  static void _out(String line) {
    if (testSink != null) {
      testSink!(line);
    } else {
      print(line);
    }
  }

  /// 启用日志
  static void enable() {
    _enable = true;
  }

  /// 禁用日志
  static void disable() {
    _enable = false;
  }

  /// 输出调试信息
  static void d(String message) {
    if (_enable && kDebugMode) {
      _out('[XZLL IM DEBUG] $message');
    }
  }

  /// 输出信息
  static void i(String message) {
    if (_enable && kDebugMode) {
      _out('[XZLL IM INFO] $message');
    }
  }

  /// 输出警告
  static void w(String message) {
    if (_enable && kDebugMode) {
      _out('[XZLL IM WARNING] $message');
    }
  }

  /// 输出错误
  static void e(String message, [Object? error, StackTrace? stackTrace]) {
    if (_enable && kDebugMode) {
      _out('[XZLL IM ERROR] $message');
      if (error != null) {
        _out('  Error: $error');
      }
      if (stackTrace != null) {
        _out('  StackTrace: $stackTrace');
      }
    }
  }
}
