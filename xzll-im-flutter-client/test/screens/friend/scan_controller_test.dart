import 'dart:async';

import 'package:xzll_im_flutter_client/models/domain/user_search_result.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/friend/scan/scan_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  test('扫到本协议二维码：按 userId 精确搜人（searchType=1）', () async {
    final searched = <Map<String, dynamic>>[];
    final controller = ScanController(
      searchExecutor: ({required String keyword, required int searchType}) async {
        searched.add({'keyword': keyword, 'searchType': searchType});
        return null;
      },
    );

    await controller.handleContent('xzllim://user/u888');

    expect(searched, [
      {'keyword': 'u888', 'searchType': 1},
    ]);
  });

  test('扫到其他内容：不触发搜人，toast 展示原文', () async {
    var searched = 0;
    final controller = ScanController(
      searchExecutor: ({required String keyword, required int searchType}) async {
        searched++;
        return null;
      },
    );

    await controller.handleContent('https://example.com/hello');

    expect(searched, 0);
  });

  test('重复触发（处理中连扫）只处理一次', () async {
    var searched = 0;
    final gate = Completer<UserSearchResult?>();
    final controller = ScanController(
      searchExecutor: ({required String keyword, required int searchType}) {
        searched++;
        return gate.future;
      },
    );

    // 第一次未完成（gate 未放行），第二次进来说明防抖失效
    final first = controller.handleContent('xzllim://user/u1');
    await controller.handleContent('xzllim://user/u1');
    gate.complete(null);
    await first;

    expect(searched, 1);
  });

  test('处理完成后解锁，可扫下一个码', () async {
    final keywords = <String>[];
    final controller = ScanController(
      searchExecutor: ({required String keyword, required int searchType}) async {
        keywords.add(keyword);
        return null;
      },
    );

    await controller.handleContent('xzllim://user/u1');
    await controller.handleContent('xzllim://user/u2');

    expect(keywords, ['u1', 'u2']);
  });

  group('isAlreadyFriendError', () {
    test('匹配「已经是好友」/「已是好友」类文案', () {
      expect(isAlreadyFriendError('你们已经是好友了'), isTrue);
      expect(isAlreadyFriendError('已是好友，无需重复添加'), isTrue);
    });

    test('其他错误/空文案不匹配', () {
      expect(isAlreadyFriendError('网络异常'), isFalse);
      expect(isAlreadyFriendError(''), isFalse);
      expect(isAlreadyFriendError(null), isFalse);
    });
  });
}
