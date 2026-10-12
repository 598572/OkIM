import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/screens/post/widgets/post_publish_controller.dart';
import 'package:xzll_im_flutter_client/screens/post/widgets/post_publish_sheet.dart';

/// PP-086：发布面板拖关后列表不刷新。
///
/// `showModalBottomSheet` 的 future 在**面板关闭那一刻**就完成，不带值（null）；
/// 调用方 `post_list_view._onPublish` 见 `!= true` 直接 return，不刷新列表。
/// 而此刻发布可能仍在途，完成后 `_onSubmit` 因 `context.mounted == false` 走了
/// 兜底 toast「已发布」→ **用户看到「已发布」，列表里却没有新动态**。
///
/// 拖关这条路拦不住：modal bottom sheet 的 `onClosing` 是直调
/// `Navigator.pop(context)`（bottom_sheet.dart:724），不是 `maybePop`，
/// 所以 `PopScope(canPop: false)` 无效。只能「关了就等发布出结果」。
void main() {
  group('PP-086 发布面板关闭结果判定', () {
    test('正常点「发布」成功 → 面板带 true 关闭 → 要刷新', () {
      expect(resolvePublishSheetResult(true, null), isTrue);
    });

    test('用户主动放弃（面板带 false 关闭）→ 不刷新', () {
      expect(resolvePublishSheetResult(false, null), isFalse);
    });

    test('拖关时发布仍在途、最终成功 → 必须判定为成功（否则「已发布」却找不到新动态）', () {
      expect(
        resolvePublishSheetResult(null, true),
        isTrue,
        reason: 'PP-086：面板被拖关不代表没发布，在途发布成功了就必须让调用方刷新',
      );
    });

    test('拖关时在途发布最终失败 → 不刷新（错误另有 toast）', () {
      expect(resolvePublishSheetResult(null, false), isNull);
    });

    test('没点发布就关掉面板 → 不刷新', () {
      expect(
        resolvePublishSheetResult(null, null),
        isNull,
        reason: '没有在途发布时关面板是纯取消，不能触发无谓刷新',
      );
    });
  });

  group('PP-086 在途发布句柄', () {
    test('发布在途时可被外部取到结果，完成后自动清空', () async {
      final gate = Completer<ApiResponse<dynamic>>();
      final c = PostPublishController(onPublish: (_) => gate.future);
      c.contentController.text = '今天天气不错';

      final f = c.submit();
      expect(
        c.inFlightSubmit,
        isNotNull,
        reason: 'PP-086：面板被拖关后，sheet 要靠它等出结果再决定刷不刷新',
      );

      gate.complete(ApiResponse.success(1));
      await f;
      expect(c.inFlightSubmit, isNull, reason: '完成后必须清空，别把已结束的请求当成在途');
      c.onClose();
    });

    test('没发布时没有在途句柄（避免误等 / 误刷新）', () {
      final c = PostPublishController(onPublish: (_) async => ApiResponse.success(1));
      expect(c.inFlightSubmit, isNull);
      c.onClose();
    });
  });
}
