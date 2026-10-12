import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/message_bubble.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// CH7W-062：聊天气泡头像尺寸对齐档位体系。
///
/// 盘点实锤（见 docs/ch7-polish/issue-backlog.md CH7W-062）：最高频三场景
/// 各一档——气泡 36 < 会话列表 48 > 通讯录 40，顺序颠倒于直觉；微信基准
/// 列表场景统一一档、正文行内头像略小半档。本文件钉住气泡走 40×40 方形
/// 圆角 r8（36→40 是本轮收口，48 列表档归会话/通讯录两页）。
///
/// CH7W-065：头像影子收编 OkAvatar 后，档位契约改钉在组件入参
/// （OkAvatarSize.l=40）+ 无 URL 兜底渲染盒（40×40 方形圆角 r8 +
/// avatarColorFor 统一取色），断言随之适配，测试意图不变。
ChatMessage _textMsg() => ChatMessage(
      clientMsgId: 'c1',
      msgId: 's1',
      content: '你好',
      fromUserId: '1002',
      toUserId: '1001',
      type: MessageType.text.code,
      status: MessageStatus.serverReceived,
      timestamp: DateTime(2026, 8, 19, 12, 0),
      chatId: '100-1-1001-1002',
    );

Widget _wrap(ChatMessage message) => MaterialApp(
  home: Scaffold(
    body: MessageBubble(
      message: message,
      isMe: false,
      otherAvatarUrl: '',
      otherDisplayName: '对方',
    ),
  ),
);

void main() {
  testWidgets('气泡头像为 OkAvatar l 档 40×40 方形圆角 r8（CH7W-065 收编）', (tester) async {
    await tester.pumpWidget(_wrap(_textMsg()));
    await tester.pump();

    // 档位契约：气泡头像归档 l 档（=40），不得回退漂移值 36 或他档
    final avatar = tester.widget<OkAvatar>(find.byType(OkAvatar));
    expect(avatar.size, 40,
        reason: '气泡头像应为 l 档 40（旧漂移值 36 已随三场景档位统一取消）');
    expect(avatar.square, isTrue, reason: '方形头像契约（CH7W-053）');

    // 无 URL 走彩底兜底：渲染盒 40×40（tight 约束）+ 方形圆角 r8
    // + avatarColorFor 统一取色
    final fallbackBox = tester
        .widgetList<Container>(find.byType(Container))
        .where((c) {
          final d = c.decoration;
          if (d is! BoxDecoration || d.borderRadius == null) return false;
          final cs = c.constraints;
          return cs != null &&
              cs.maxWidth == 40 &&
              cs.minWidth == 40 &&
              cs.maxHeight == 40 &&
              cs.minHeight == 40;
        })
        .first;
    final deco = fallbackBox.decoration as BoxDecoration;
    expect(
      deco.borderRadius!.resolve(TextDirection.ltr),
      BorderRadius.circular(OkRadius.r8),
      reason: '头像必须方形圆角 r8，不得回退圆形或异形弧度',
    );
    expect(deco.color, avatarColorFor('对方'),
        reason: 'CH7W-065：彩底取色统一走 avatarColorFor（§1.1）');
    expect(tester.takeException(), isNull);
  });
}
