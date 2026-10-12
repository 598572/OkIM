import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/models/domain/ai_answer_card.dart';
import 'package:xzll_im_flutter_client/widgets/message_bubble.dart';

/// M2 AI 回答卡（msgFormat=21）：正文 + 逐条依据 pill，每条 pill 点击回调
/// 携带 msgId（聊天页接 jumpToMessage 跳原消息）。解析失败回退纯文本。
ChatMessage _cardMessage(String content) {
  return ChatMessage(
    clientMsgId: 'c-1',
    msgId: 's-1',
    content: content,
    fromUserId: 'bot',
    toUserId: 'g1',
    type: 21, // MsgFormatEnum.AI_ANSWER_CARD
    status: MessageStatus.serverReceived,
    timestamp: DateTime(2026, 10, 7, 12, 0),
    chatId: '100-2-g1',
  );
}

const _cardJson = '{"text":"集合地点在西门B口，人均预算120",'
    '"citations":['
    '{"msgId":"7001","summary":"早八点西门B口集合","nickname":"小周","day":"10月3日"},'
    '{"msgId":"7002","summary":"人均预算120元","nickname":"小王","day":"10月3日"}'
    '],"fallback":"集合地点在西门B口，人均预算120\\n\\n依据：…"}';

void main() {
  testWidgets('AI 回答卡：正文与两条依据 pill 可见，pill 文案人话化', (tester) async {
    await tester.pumpWidget(GetMaterialApp(
      home: Scaffold(
        body: MessageBubble(message: _cardMessage(_cardJson), isMe: false),
      ),
    ));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('集合地点在西门B口，人均预算120'), findsOneWidget,
        reason: '正文渲染为气泡文本');
    expect(
        find.text('10月3日 小周「早八点西门B口集合」'), findsOneWidget,
        reason: '依据 pill 人话标签（日期+昵称+摘要）');
    expect(find.text('10月3日 小王「人均预算120元」'), findsOneWidget);
    // fallback 不得整泡透出（只在纯文本降级时可见）
    expect(find.textContaining('fallback'), findsNothing);
  });

  testWidgets('点击依据 pill → onCitationTap 携带对应 msgId', (tester) async {
    final tapped = <String>[];
    await tester.pumpWidget(GetMaterialApp(
      home: Scaffold(
        body: MessageBubble(
          message: _cardMessage(_cardJson),
          isMe: false,
          onCitationTap: tapped.add,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('10月3日 小王「人均预算120元」'));
    await tester.pumpAndSettle();

    expect(tapped, ['7002'], reason: '每条依据可点，回调带各自 msgId');
  });

  testWidgets('type=21 但 content 非 JSON（脏数据）→ 回退纯文本不崩', (tester) async {
    await tester.pumpWidget(GetMaterialApp(
      home: Scaffold(
        body: MessageBubble(
          message: _cardMessage('这不是JSON，只是普通文本'),
          isMe: false,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('这不是JSON，只是普通文本'), findsOneWidget,
        reason: '解析失败回退纯文本渲染（降级语义）');
  });

  testWidgets('模型：无素材引用回退「依据 msgId」标签；非法 JSON 返回 null', (tester) async {
    final card = AiAnswerCard.tryParse(
        '{"text":"答案","citations":[{"msgId":"9"}],"fallback":"答案"}');
    expect(card, isNotNull);
    expect(card!.citations.single.label, '依据 9');
    expect(AiAnswerCard.tryParse('普通文本'), isNull);
    expect(AiAnswerCard.tryParse('{"no_text":1}'), isNull);
  });
}
