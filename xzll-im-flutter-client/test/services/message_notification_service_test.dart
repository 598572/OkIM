import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/services/message_notification_service.dart';

/// CH7W-003（进程活着档）：退后台收消息弹系统通知的判定契约。
///
/// 微信语义：前台有 UI 不弹系统通知；自己消息回显不弹；正打开的会话
/// 不弹（实时 UI 已展示）；系统消息不弹；通话消息走 CallManager 来电
/// 通知不重复弹。
void main() {
  ChatMessage msg({
    String from = '1002',
    String chatId = '100-1-1001-1002',
    int type = 1,
    String content = 'hi',
  }) =>
      ChatMessage(
        clientMsgId: 'c1',
        msgId: 'm1',
        content: content,
        fromUserId: from,
        toUserId: '1001',
        type: type,
        status: MessageStatus.unRead,
        timestamp: DateTime(2026, 8, 28, 15, 0),
        chatId: chatId,
      );

  test('后台 + 他人消息 → 弹', () {
    expect(
      MessageNotificationService.shouldNotify(
        message: msg(),
        currentUserId: '1001',
        currentOpenChatId: null,
        lifecycle: AppLifecycleState.paused,
      ),
      isTrue,
    );
  });

  test('前台（resumed）→ 不弹（UI 已实时展示）', () {
    expect(
      MessageNotificationService.shouldNotify(
        message: msg(),
        currentUserId: '1001',
        currentOpenChatId: null,
        lifecycle: AppLifecycleState.resumed,
      ),
      isFalse,
    );
  });

  test('自己消息的回显（from==me）→ 不弹', () {
    expect(
      MessageNotificationService.shouldNotify(
        message: msg(from: '1001'),
        currentUserId: '1001',
        currentOpenChatId: null,
        lifecycle: AppLifecycleState.paused,
      ),
      isFalse,
    );
  });

  test('正打开的会话消息 → 不弹（正在看）', () {
    expect(
      MessageNotificationService.shouldNotify(
        message: msg(chatId: '100-1-1001-1002'),
        currentUserId: '1001',
        currentOpenChatId: '100-1-1001-1002',
        lifecycle: AppLifecycleState.paused,
      ),
      isFalse,
    );
  });

  test('系统消息 → 不弹', () {
    expect(
      MessageNotificationService.shouldNotify(
        message: msg(type: MessageType.system.code),
        currentUserId: '1001',
        currentOpenChatId: null,
        lifecycle: AppLifecycleState.paused,
      ),
      isFalse,
    );
  });

  test('通话消息 → 不弹（CallManager 来电通知已覆盖，避免双弹）', () {
    expect(
      MessageNotificationService.shouldNotify(
        message: msg(type: MessageType.call.code),
        currentUserId: '1001',
        currentOpenChatId: null,
        lifecycle: AppLifecycleState.paused,
      ),
      isFalse,
    );
  });

  test('通知正文摘要：文本原样 / 图片 [图片]', () {
    expect(
      MessageNotificationService.summaryOf(msg(content: 'hello')),
      'hello',
    );
    expect(
      MessageNotificationService.summaryOf(msg(type: 4, content: '{}')),
      '[图片]',
    );
  });
}
