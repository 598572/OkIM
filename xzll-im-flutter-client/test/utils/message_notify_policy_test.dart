import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/enum/message_type.dart';
import 'package:xzll_im_flutter_client/utils/message_notify_policy.dart';

void main() {
  group('decideMessageNotification', () {
    // 默认场景：别人发来的文本、前台、未打开该会话
    MessageNotifyDecision decide({
      int? messageType,
      String fromUserId = '1002',
      String currentUserId = '1001',
      String chatId = 'c2c-1001-1002',
      String currentOpenChatId = '',
      bool isAppForeground = true,
      bool isConversationMuted = false,
      String? senderName,
      String? contentText,
    }) {
      return decideMessageNotification(
        messageType: messageType ?? MessageType.text.code,
        fromUserId: fromUserId,
        currentUserId: currentUserId,
        chatId: chatId,
        currentOpenChatId: currentOpenChatId,
        isAppForeground: isAppForeground,
        isConversationMuted: isConversationMuted,
        senderName: senderName,
        contentText: contentText,
      );
    }

    test('自己发的消息: suppressed', () {
      final d = decide(fromUserId: '1001', currentUserId: '1001');
      expect(d.kind, MessageNotifyKind.suppressed);
    });

    test('系统消息(type=9): suppressed', () {
      final d = decide(messageType: MessageType.system.code);
      expect(d.kind, MessageNotifyKind.suppressed);
    });

    test('撤回消息(type=10): suppressed', () {
      final d = decide(messageType: MessageType.recall.code);
      expect(d.kind, MessageNotifyKind.suppressed);
    });

    test('当前会话已打开: suppressed', () {
      final d = decide(
        chatId: 'c2c-1001-1002',
        currentOpenChatId: 'c2c-1001-1002',
      );
      expect(d.kind, MessageNotifyKind.suppressed);
    });

    test('当前会话为空字符串时不当作已打开', () {
      // currentOpenChatId 为空 → 不应误判为已打开
      final d = decide(chatId: '', currentOpenChatId: '');
      expect(d.kind, MessageNotifyKind.inAppBanner);
    });

    test('应用在后台: suppressed', () {
      final d = decide(isAppForeground: false);
      expect(d.kind, MessageNotifyKind.suppressed);
    });

    test('免打扰会话: suppressed（不弹横幅）', () {
      final d = decide(isConversationMuted: true);
      expect(d.kind, MessageNotifyKind.suppressed);
    });

    test('未免打扰(默认): 正常 inAppBanner', () {
      final d = decide(isConversationMuted: false);
      expect(d.kind, MessageNotifyKind.inAppBanner);
    });

    test('前台收到别人文本消息: inAppBanner + title=senderName', () {
      final d = decide(
        messageType: MessageType.text.code,
        senderName: '张三',
        contentText: '你好',
      );
      expect(d.kind, MessageNotifyKind.inAppBanner);
      expect(d.title, '张三');
      expect(d.body, '你好');
    });

    test('senderName 为空时 title 回退为 fromUserId', () {
      final d = decide(fromUserId: '1002', senderName: null);
      expect(d.title, '1002');
    });

    test('senderName 为空字符串时 title 回退为 fromUserId', () {
      final d = decide(fromUserId: '1002', senderName: '');
      expect(d.title, '1002');
    });

    test('图片消息: body 为 [图片]', () {
      final d = decide(messageType: MessageType.image.code);
      expect(d.body, '[图片]');
    });

    test('语音消息: body 为 [语音]', () {
      final d = decide(messageType: MessageType.voice.code);
      expect(d.body, '[语音]');
    });

    test('视频消息: body 为 [视频]', () {
      final d = decide(messageType: MessageType.video.code);
      expect(d.body, '[视频]');
    });

    test('位置消息: body 为 [位置]', () {
      final d = decide(messageType: MessageType.location.code);
      expect(d.body, '[位置]');
    });

    test('文件消息: body 为 [文件]', () {
      final d = decide(messageType: MessageType.file.code);
      expect(d.body, '[文件]');
    });

    test('表情消息: body 为 [表情]', () {
      final d = decide(messageType: MessageType.emoji.code);
      expect(d.body, '[表情]');
    });

    test('链接消息: body 为 [链接]', () {
      final d = decide(messageType: MessageType.link.code);
      expect(d.body, '[链接]');
    });

    test('合并转发消息: body 为 [聊天记录]', () {
      final d = decide(messageType: MessageType.mergeForward.code);
      expect(d.body, '[聊天记录]');
    });

    test('不同 chatId(非当前打开): inAppBanner', () {
      final d = decide(
        chatId: 'c2c-1001-1002',
        currentOpenChatId: 'c2c-1001-1003',
      );
      expect(d.kind, MessageNotifyKind.inAppBanner);
    });

    test('suppressed 哨兵的 title/body 为空', () {
      expect(MessageNotifyDecision.suppressed.title, '');
      expect(MessageNotifyDecision.suppressed.body, '');
      expect(
        MessageNotifyDecision.suppressed.kind,
        MessageNotifyKind.suppressed,
      );
    });

    test('群聊消息(别人发、前台、未打开): inAppBanner', () {
      // 群聊 chatId 格式 100-2-{groupId}；纯函数不依赖 chatId 格式
      final d = decide(
        messageType: MessageType.text.code,
        fromUserId: '1002',
        currentUserId: '1001',
        chatId: '100-2-groupA',
        currentOpenChatId: '',
        isAppForeground: true,
        senderName: '李四',
        contentText: '大家早上好',
      );
      expect(d.kind, MessageNotifyKind.inAppBanner);
      expect(d.title, '李四');
      expect(d.body, '大家早上好');
    });
  });
}
