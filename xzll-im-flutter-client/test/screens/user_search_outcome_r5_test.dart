import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/user_search_screen.dart';

/// PP-034：断网搜索被伪装成「未找到该用户」。
///
/// 原实现：`response.success == false` 时只清空结果、**不置 `_searchError`**；
/// 而 `user_search_screen` 里那条 `catch` 因服务层
/// （`friend_service.quickSearchUsers`）把异常 catch 成 `ApiResponse.error`
/// 返回、**不抛出**，**永远不可达** → 断网时 `_searchError` 恒 false
/// → 渲染「未找到该用户」。
///
/// 本组用例把该契约钉死在纯函数上：**success==false 一律是失败，不是未找到**。
/// 该用例在修复前必然失败（当时没有这个函数），修复后通过。
void main() {
  group('classifySearchResponse（纯函数）', () {
    test('success=false → 失败（**不得**判成未找到）', () {
      expect(
        classifySearchResponse(success: false, resultCount: 0),
        SearchOutcome.failed,
        reason: 'PP-034：断网/服务异常必须是失败态，不能被伪装成「未找到该用户」',
      );
    });

    test('success=false 但带结果数（防御）→ 仍是失败', () {
      expect(
        classifySearchResponse(success: false, resultCount: 3),
        SearchOutcome.failed,
      );
    });

    test('success=true 且空结果 → 未找到（这才是真的没搜到）', () {
      expect(
        classifySearchResponse(success: true, resultCount: 0),
        SearchOutcome.notFound,
      );
    });

    test('success=true 且有结果 → 有结果', () {
      expect(
        classifySearchResponse(success: true, resultCount: 1),
        SearchOutcome.results,
      );
    });
  });
}
