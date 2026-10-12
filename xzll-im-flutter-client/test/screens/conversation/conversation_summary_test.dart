import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_summary.dart';

/// 会话摘要分段纯函数单测（分片 1 照稿）：
/// 草稿红前缀「草稿：」/ 群聊发送者前缀 / 消息类型前缀 [图片] 各成一段，
/// 视图按段着色（danger / text-2 / text-3）。
Conversation conv({
  String? draft,
  String? lastMessage,
  int? chatType,
  int? lastMsgFormat,
  String? lastMessageSenderName,
  bool atMeFlag = false,
}) {
  return Conversation(
    name: '会话',
    headImage: '',
    lastMessage: lastMessage,
    timestamp: '',
    userId: '1001',
    unreadCount: 0,
    chatType: chatType,
    lastMsgFormat: lastMsgFormat,
    lastMessageSenderName: lastMessageSenderName,
    draft: draft,
    atMeFlag: atMeFlag,
  );
}

void main() {
  group('草稿前缀（danger 红段）', () {
    test('有草稿：返回 [草稿：, 草稿文本]，忽略 lastMessage', () {
      final segments = buildConversationSegments(
        conv(draft: '明天见', lastMessage: '历史消息'),
      );
      expect(segments, hasLength(2));
      expect(segments[0].text, '草稿：');
      expect(segments[0].style, ConversationSegmentStyle.draft);
      expect(segments[1].text, '明天见');
      expect(segments[1].style, ConversationSegmentStyle.plain);
    });

    test('草稿超 15 字截断加省略号', () {
      final segments = buildConversationSegments(
        conv(draft: '一二三四五六七八九十一二三四五六七八'),
      );
      expect(segments[1].text, '一二三四五六七八九十一二三四五...');
    });

    test('草稿为空串：按无草稿处理，走 lastMessage', () {
      final segments = buildConversationSegments(
        conv(draft: '', lastMessage: '你好'),
      );
      expect(segments.map((s) => s.text), ['你好']);
      expect(segments.first.style, ConversationSegmentStyle.plain);
    });
  });

  group('无草稿路径', () {
    test('无 lastMessage：空分段', () {
      expect(buildConversationSegments(conv()), isEmpty);
    });

    test('C2C 文本：plain 段，20 字截断', () {
      final segments = buildConversationSegments(
        conv(
          lastMessage: '一二三四五六七八九十一二三四五六七八九十一二',
          chatType: 1,
          lastMsgFormat: 1,
        ),
      );
      expect(segments, hasLength(1));
      expect(segments[0].style, ConversationSegmentStyle.plain);
      expect(segments[0].text, '一二三四五六七八九十一二三四五六七八九十...');
    });

    test('群聊文本：发送者前缀段 + 正文段', () {
      final segments = buildConversationSegments(
        conv(
          lastMessage: '今晚评审',
          chatType: 2,
          lastMsgFormat: 1,
          lastMessageSenderName: '林哥',
        ),
      );
      expect(segments, hasLength(2));
      expect(segments[0].text, '林哥: ');
      expect(segments[0].style, ConversationSegmentStyle.sender);
      expect(segments[1].text, '今晚评审');
    });

    test('群聊图片：发送者段 + 类型段 [图片]', () {
      final segments = buildConversationSegments(
        conv(
          lastMessage: '',
          chatType: 2,
          lastMsgFormat: 4,
          lastMessageSenderName: '小周',
        ),
      );
      expect(segments, hasLength(2));
      expect(segments[0].style, ConversationSegmentStyle.sender);
      expect(segments[1].text, '[图片]');
      expect(segments[1].style, ConversationSegmentStyle.typeTag);
    });

    test('无 lastMsgFormat：plain 段 20 字截断', () {
      final segments = buildConversationSegments(
        conv(lastMessage: 'abcdefghijklmnopqrstuvwxyz'),
      );
      expect(segments.single.style, ConversationSegmentStyle.plain);
      expect(segments.single.text, 'abcdefghijklmnopqrst...');
    });
  });

  group('fallbackGroupName 群会话兜底名 (CH7W-043)', () {
    Conversation groupConv({
      String? groupName,
      String name = '',
      String? groupId,
      String? chatId,
      int? chatType = 2,
    }) {
      return Conversation(
        name: name,
        headImage: '',
        lastMessage: '你好',
        timestamp: '',
        userId: '1001',
        unreadCount: 0,
        chatType: chatType,
        groupId: groupId,
        groupName: groupName,
        chatId: chatId,
        lastMsgFormat: 1,
      );
    }

    test('群名优先', () {
      expect(fallbackGroupName(groupConv(groupName: '开发群')), '开发群');
    });

    test('无群名用会话名', () {
      expect(
        fallbackGroupName(groupConv(groupName: null, name: '临时群')),
        '临时群',
      );
    });

    test('均无 → 群聊(群ID尾号 4 位)', () {
      expect(fallbackGroupName(groupConv(groupId: '1234567890')), '群聊(7890)');
    });

    test('群 ID 不足 4 位原样显示', () {
      expect(fallbackGroupName(groupConv(groupId: '123')), '群聊(123)');
    });

    test('无 groupId 时用 chatId 尾号兜底', () {
      expect(fallbackGroupName(groupConv(groupId: null, chatId: 'g-9-4567')), '群聊(4567)');
    });

    test('全无 ID → 群聊', () {
      expect(fallbackGroupName(groupConv(groupId: null, chatId: null)), '群聊');
    });

    test('空串群名/会话名按缺失处理', () {
      expect(
        fallbackGroupName(
          groupConv(groupName: '', name: '', groupId: '1234567890'),
        ),
        '群聊(7890)',
      );
    });

    test('单聊不受影响：直接返回展示名', () {
      expect(fallbackGroupName(groupConv(chatType: 1, name: '阿伟')), '阿伟');
    });
  });

  group('有人@我前缀（CH7W-069，danger 红段）', () {
    test('atMeFlag=true：首段 [有人@我]（atMe 样式），后接发送者与内容', () {
      final segments = buildConversationSegments(
        conv(
          atMeFlag: true,
          chatType: 2,
          lastMessageSenderName: '张三',
          lastMessage: '收到',
          lastMsgFormat: 1,
        ),
      );
      expect(segments[0].text, '[有人@我]');
      expect(segments[0].style, ConversationSegmentStyle.atMe);
      expect(segments[1].text, '张三: ');
      expect(segments[1].style, ConversationSegmentStyle.sender);
    });

    test('atMeFlag=false：不产生该段', () {
      final segments = buildConversationSegments(
        conv(chatType: 2, lastMessage: 'hi', lastMsgFormat: 1),
      );
      expect(segments.map((s) => s.style), isNot(contains(ConversationSegmentStyle.atMe)));
    });

    test('草稿优先：有草稿时不显示 @ 提示段（微信语义）', () {
      final segments = buildConversationSegments(
        conv(atMeFlag: true, draft: '明天见'),
      );
      expect(segments.map((s) => s.style), isNot(contains(ConversationSegmentStyle.atMe)));
      expect(segments[0].text, '草稿：');
    });
  });
group('NP-06：未知消息格式（lastMsgFormat=0）不得显示「[消息]」', () {
  test('format=0 且 lastMessage 有文本 → 显示文本（不显示 [消息]）', () {
    final segments = buildConversationSegments(
      conv(lastMessage: '哈哈', lastMsgFormat: 0),
    );
    expect(
      segments.map((s) => s.text).join(),
      isNot(contains('[消息]')),
      reason: 'NP-06：群会话预览「[消息]」无信息量——有正文就显示正文',
    );
    expect(segments.map((s) => s.text).join(), '哈哈');
  });

  test('format=0 且 lastMessage 为空 → 仍显示「[消息]」兜底', () {
    final segments = buildConversationSegments(
      conv(lastMessage: '', lastMsgFormat: 0),
    );
    expect(segments.map((s) => s.text).join(), '[消息]');
  });

  test('未知格式 + 非空文本 → 不显示类型标签段，走纯文本段', () {
    final segments = buildConversationSegments(
      conv(lastMessage: '明天开会', lastMsgFormat: 0),
    );
    expect(
      segments.where((s) => s.style == ConversationSegmentStyle.typeTag),
      isEmpty,
      reason: '未知格式没有类型语义，不该挂类型标签样式',
    );
  });
});

}


