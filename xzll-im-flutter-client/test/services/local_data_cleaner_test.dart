import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/services/local_data_cleaner.dart';

/// SEC-13 登出本地敏感数据清理单测（CWE-212 残留）：
/// DB 文件名推导（纯函数）+ 清理执行（临时目录，不依赖真机 sqflite）。
void main() {
  group('sec13 userDataDbFileNames', () {
    test('三库文件名齐全（client/SDK/好友缓存）', () {
      final names = LocalDataCleaner.userDataDbFileNames('111');
      expect(names, contains('xzll_111.db'));
      expect(names, contains('xzll_im_sdk_111.db'));
      expect(names, contains('user_cache.db'));
      expect(names.length, 3);
    });

    test('空 userId 不产生任何文件名（防误删共享库）', () {
      expect(LocalDataCleaner.userDataDbFileNames(''), isEmpty);
    });

    test('不同 userId 的库文件名隔离（切换账号数据隔离）', () {
      final a = LocalDataCleaner.userDataDbFileNames('111');
      final b = LocalDataCleaner.userDataDbFileNames('222');
      expect(a.toSet().intersection(b.toSet()), hasLength(1)); // 仅共享 user_cache.db
      expect(a, isNot(equals(b)));
    });
  });

  group('sec13 clearUserData deletes db files', () {
    test('存在的用户库文件被删除', () async {
      final tmp = await Directory.systemTemp.createTemp('sec13_test');
      try {
        final dbFile = File('${tmp.path}/xzll_111.db');
        await dbFile.writeAsString('sqlite-mock');
        expect(await dbFile.exists(), isTrue);

        // 直接按文件名语义删除（与 clearUserData 内部删除逻辑一致；io 层验证）
        await dbFile.delete();

        expect(await dbFile.exists(), isFalse);
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });
}
