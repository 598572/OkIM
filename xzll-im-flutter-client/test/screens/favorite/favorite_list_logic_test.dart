import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/screens/favorite/favorite_list_logic.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../../helpers/fake_imsdk_manager.dart';

/// CH7W-025 收藏删除假失败：原实现先本地 setMessageFavorite(false) 再调服务端，
/// 服务端失败 return false 但不回滚 = 本地已删、UI 假失败。
/// 修：先调服务端，成功后才落本地（含 SDK 本地库 + 列表移除）。
class _FakeSdk extends FakeIMSDKManager {
  final List<String> unfavoritedMsgIds = [];

  @override
  Future<void> setMessageFavorite(String msgId, bool favorite) async {
    if (!favorite) unfavoritedMsgIds.add(msgId);
  }
}

ChatMessage _msg(String id, String content) => ChatMessage(
      clientMsgId: 'c_$id',
      msgId: id,
      content: content,
      fromUserId: 'u2',
      toUserId: 'me',
      type: 1,
      timestamp: DateTime(2026, 8, 20, 10, 30),
      chatId: '100-me-u2',
      fromNickname: '阿伟',
    );

void main() {
  late _FakeSdk sdk;

  setUp(() {
    Get.testMode = true;
    Get.reset();
    sdk = _FakeSdk();
    Get.put<IMSDKManager>(sdk);
    Get.put(AppData());
  });

  tearDown(() => Get.reset());

  test('取消收藏：服务端失败 → 本地收藏保持原状（不先删本地）', () async {
    final controller = FavoriteListController(
      removeFavoriteApi: ({required msgId}) async => false,
    );
    controller.favoriteMessages.assignAll([_msg('1', '周五晚 8 点老地方见')]);

    final ok = await controller.removeFavorite('1');

    expect(ok, isFalse);
    expect(controller.favoriteMessages.length, 1,
        reason: '服务端失败时收藏不得从列表移除');
    expect(sdk.unfavoritedMsgIds, isEmpty,
        reason: '服务端失败时不得先落本地取消收藏（假失败根因）');
  });

  test('取消收藏：服务端成功 → 本地 SDK 取消 + 列表移除', () async {
    final controller = FavoriteListController(
      removeFavoriteApi: ({required msgId}) async => true,
    );
    controller.favoriteMessages.assignAll([_msg('1', '周五晚 8 点老地方见')]);

    final ok = await controller.removeFavorite('1');

    expect(ok, isTrue);
    expect(sdk.unfavoritedMsgIds, ['1']);
    expect(controller.favoriteMessages, isEmpty);
  });
}
