import 'package:flutter_test/flutter_test.dart';

import '../fakes/sdk_test_harness.dart';

/// feat-message-favorite：SDK 本地收藏 DB 行为。
/// 收藏 → 收藏列表可见 → 取消 → 收藏列表移除。
void main() {
  late TestSandbox s;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
  });

  test('收藏/取消收藏切换本地 DB 状态', () async {
    await s.connectAs('1001');
    await s.client.sendTextMessage(
      '1002',
      'hello-fav',
      callback: (ok, {clientMsgId, serverMsgId, content, errorMsg}) {},
    );
    await s.pump();

    final messages = await s.client.getMessagesByChatId('100-1-1001-1002');
    final target = messages.firstWhere((m) => m.content == 'hello-fav');
    expect(target.msgId, isNotEmpty, reason: 'ACK 应回填服务端 msgId 才能收藏');

    await s.client.setMessageFavorite(target.msgId, true);
    var favs = await s.client.getFavoriteMessages();
    expect(favs.any((m) => m.content == 'hello-fav'), isTrue);
    expect(favs.first.isFavorite, isTrue);

    await s.client.setMessageFavorite(target.msgId, false);
    favs = await s.client.getFavoriteMessages();
    expect(favs.any((m) => m.content == 'hello-fav'), isFalse);
  });
}
