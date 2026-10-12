import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/screens/search/global_search_logic.dart';
import 'package:xzll_im_flutter_client/screens/search/global_search_view.dart';

/// NP-01（P1）：消息搜索失败伪装成空结果。
///
/// 真机实锤（device/08、09）：断网搜索 15s 超时 → UI 从转圈直接落「未找到相关消息」。
/// CH7W 轮已加 `searchFailed` 失败态文案，但**没有重试入口**——用户断网搜一次失败后，
/// 想重试只能清空输入重输。补「重试」按钮（与 PP-079/PP-034 失败态同一套写法）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    Get.testMode = true;
    Get.reset();
    final appData = AppData();
    appData.user.value = User(id: 'me', userName: 'me');
    Get.put<AppData>(appData);
  });
  tearDown(() => Get.reset());

  group('NP-01 搜索失败态重试', () {
    testWidgets('失败态 → 显示「重试」按钮；点击后重新发请求', (tester) async {
      var calls = 0;
      final gate = Completer<Map<String, dynamic>?>();
      final logic = Get.put(GlobalSearchLogic(
        searchMessages:
            ({required String keyword, required int page, required int size}) {
          calls++;
          if (calls == 1) throw Exception('network error'); // 第一次失败
          return gate.future;
        },
      ));

      await tester.pumpWidget(const GetMaterialApp(home: GlobalSearchView()));
      await logic.search('abc');
      await tester.pump();

      expect(find.text('搜索失败'), findsOneWidget);
      expect(
        find.text('未找到相关消息'),
        findsNothing,
        reason: 'NP-01：失败不得伪装成「未找到」（P1 原判）',
      );
      expect(find.text('重试'), findsOneWidget, reason: 'NP-01：失败态必须有重试入口');

      await tester.tap(find.text('重试'));
      await tester.pump();
      expect(calls, 2, reason: '点重试必须真的重新发请求');

      gate.complete({'total': 0, 'hasMore': false, 'messages': []});
      await tester.pumpAndSettle();
      expect(find.text('未找到相关消息'), findsOneWidget);
    });

    testWidgets('成功路径不受影响（无失败态时无重试按钮）', (tester) async {
      Get.put(GlobalSearchLogic(
        searchMessages:
            ({required String keyword, required int page, required int size}) async =>
                {'total': 0, 'hasMore': false, 'messages': []},
      ));
      await tester.pumpWidget(const GetMaterialApp(home: GlobalSearchView()));
      final logic = Get.find<GlobalSearchLogic>();
      await logic.search('zzz');
      await tester.pump();

      expect(find.text('重试'), findsNothing);
    });
  });
/// NP-01 真根因（真机复现后发现，比方案描述更靠下）：
/// `UserApi.searchMessages` 把**所有异常吞掉返回 null**（user_api.dart:1070），
/// 而 `_doSearch` 只在 `catch` 分支置 `searchFailed` —— 那段 catch 是**死代码**。
/// 断网时 result==null 既不置失败标记、又无条件把 searchFailed 清成 false
/// → UI 落到「未找到相关消息」。真机 device/08、09 与本次复验均为此现象。

  TestWidgetsFlutterBinding.ensureInitialized();

  group('NP-01 请求失败不得伪装成「未找到」', () {
    setUp(() {
      Get.testMode = true;
      Get.reset();
      final appData = AppData();
      appData.user.value = User(id: 'me', userName: 'me');
      Get.put<AppData>(appData);
    });
    tearDown(() => Get.reset());

    test('searchMessages 返回 null（吞异常）→ searchFailed 置位', () async {
      final logic = Get.put(GlobalSearchLogic(
        searchMessages: ({required String keyword, required int page, required int size}) async =>
            null, // 生产路径：网络异常被 UserApi 吞掉后返回 null
      ));

      await logic.search('001');

      expect(
        logic.searchFailed.value,
        isTrue,
        reason: 'NP-01：null 是「请求失败」不是「空结果」——不能显示「未找到相关消息」',
      );
    });

    test('成功返回空结果 → 不置失败（仍显示「未找到」）', () async {
      final logic = Get.put(GlobalSearchLogic(
        searchMessages: ({required String keyword, required int page, required int size}) async =>
            {'total': 0, 'hasMore': false, 'messages': []},
      ));

      await logic.search('zzz');

      expect(logic.searchFailed.value, isFalse,
          reason: '空结果是合法结果，不该显示失败态');
    });
  });
}
