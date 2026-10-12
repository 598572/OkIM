import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/screens/conversation/utils/conversation_settings_merge.dart';

void main() {
  Conversation conv({
    bool isPinned = false,
    bool isMuted = false,
    int unreadCount = 0,
    String chatId = '100-2-1',
  }) {
    return Conversation(
      chatId: chatId,
      name: '',
      headImage: '',
      lastMessage: '',
      timestamp: '',
      userId: '100',
      isPinned: isPinned,
      isMuted: isMuted,
      unreadCount: unreadCount,
    );
  }

  test('服务端无设置、本地已置顶 → 合并后保留置顶（刷新不丢）', () {
    final merged = mergeConversationWithLocalSettings(
      server: conv(),
      local: conv(isPinned: true),
    );
    expect(merged.isPinned, isTrue);
    expect(merged.isMuted, isFalse);
  });

  test('服务端无设置、本地已免打扰 → 合并后保留免打扰', () {
    final merged = mergeConversationWithLocalSettings(
      server: conv(),
      local: conv(isMuted: true),
    );
    expect(merged.isMuted, isTrue);
    expect(merged.isPinned, isFalse);
  });

  test('服务端已置顶/免打扰 → 尊重服务端', () {
    final merged = mergeConversationWithLocalSettings(
      server: conv(isPinned: true, isMuted: true),
      local: conv(),
    );
    expect(merged.isPinned, isTrue);
    expect(merged.isMuted, isTrue);
  });

  test('未读数等业务字段保持服务端值', () {
    final merged = mergeConversationWithLocalSettings(
      server: conv(unreadCount: 7),
      local: conv(isPinned: true, unreadCount: 0),
    );
    expect(merged.unreadCount, 7);
    expect(merged.isPinned, isTrue);
  });
}
