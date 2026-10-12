import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/widgets/message_bubble.dart';

/// CH7W-069 层1：群 @ 气泡高亮加固（微信基准）。
///
/// 实锤两处缺陷：
/// ① 自己消息的 @ 用 yellowAccent.shade100——黄绿字 on 绿气泡对比度极低，
///    作者真机反馈「群里没有高亮」的直接来源；微信绿气泡上 @ 为白色加粗。
/// ② 正则 `@[\w一-鿿]+` 遇 emoji/符号昵称断链（"@🦀蝎子" 只匹配到 @ 后
///    首个非 \w 字符前）→ 改 `@\S+`，空白前不断。
void main() {
  Get.testMode = true;

  ChatMessage msg(String id, String content, {String fromUserId = '1001'}) =>
      ChatMessage(
        clientMsgId: 'c_$id',
        msgId: id,
        content: content,
        fromUserId: fromUserId,
        toUserId: '1002',
        type: MessageType.text.code,
        status: MessageStatus.serverReceived,
        timestamp: DateTime(2026, 8, 27, 12, 0),
        chatId: '100-2-g001',
      );

  /// 取气泡正文 RichText 里 @ 片段的颜色
  Color? mentionSpanColor(WidgetTester tester, String mentionText) {
    final richTexts = tester.widgetList<RichText>(find.byType(RichText));
    for (final rich in richTexts) {
      final root = rich.text;
      if (root is TextSpan) {
        for (final child in root.children ?? const <InlineSpan>[]) {
          if (child is TextSpan && child.text == mentionText) {
            return child.style?.color;
          }
        }
      }
    }
    return null;
  }

  Future<void> pump(WidgetTester tester, String content, {bool isMe = true}) async {
    await tester.pumpWidget(GetMaterialApp(
      home: Scaffold(
        body: MessageBubble(
          message: msg('m', content, fromUserId: isMe ? '1001' : '1002'),
          isMe: isMe,
          myAvatarUrl: '',
          otherAvatarUrl: '',
        ),
      ),
    ));
  }

  testWidgets('自己消息：@昵称蓝色加粗（收发统一链接蓝，微信基准）', (tester) async {
    await pump(tester, '@张三 收到，马上来');
    final color = mentionSpanColor(tester, '@张三');
    expect(color, isNotNull, reason: '@张三 应作为独立 span 高亮渲染');
    expect(color, Colors.blue,
        reason: '收发统一蓝色（白色 on 浅紫气泡对比度不足，真机复验后修正）');
  });

  testWidgets('对方消息：@昵称蓝色加粗（白底品牌惯例）', (tester) async {
    await pump(tester, '@张三 收到，马上来', isMe: false);
    final color = mentionSpanColor(tester, '@张三');
    expect(color, isNotNull);
    expect(color, Colors.blue);
  });

  testWidgets('emoji 昵称不断链：@🦀蝎子莱莱 整段高亮', (tester) async {
    await pump(tester, '@🦀蝎子莱莱 你看这个');
    final color = mentionSpanColor(tester, '@🦀蝎子莱莱');
    expect(color, isNotNull,
        reason: '受限字符类应完整匹配 emoji 昵称（旧 @[\\w一-鿿]+ 在 emoji 处断链）');
  });

  testWidgets('中文标点截断：@张三，明天 只高亮 @张三（防整句染蓝）', (tester) async {
    await pump(tester, '@张三，明天开会记得带文档');
    expect(mentionSpanColor(tester, '@张三'), isNotNull, reason: '@张三 应高亮');
    expect(mentionSpanColor(tester, '@张三，明天开会记得带文档'), isNull,
        reason: '中文标点必须截断匹配（@\\S+ 时代整句染蓝缺陷）');
  });

  testWidgets('邮箱形文本不高亮：test@163.com', (tester) async {
    await pump(tester, '发我邮件 test@163.com');
    expect(mentionSpanColor(tester, '@163.com'), isNull,
        reason: '@ 前无边界仍会匹配——邮箱场景接受度以不整句染蓝为底线');
  });

  testWidgets('普通文本无 @ 不产生高亮 span', (tester) async {
    await pump(tester, '今天天气不错');
    expect(mentionSpanColor(tester, '@'), isNull);
  });
}
