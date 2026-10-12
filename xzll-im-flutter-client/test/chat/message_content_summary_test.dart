import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/message_content_summary.dart';

/// 转发/引用/合并转发摘要必须显示「真实形态」，任何类型都不泄漏原始 JSON。
void main() {
  group('messageContentSummary 各类型真实形态', () {
    test('文本直接显示原文（content 即纯文本）', () {
      expect(messageContentSummary('你好，世界', 1), '你好，世界');
    });

    test('图片 → [图片]', () {
      expect(
        messageContentSummary(jsonEncode({'url': 'http://x/1.png'}), 4),
        '[图片]',
      );
    });

    test('语音 → [语音] Xs（提取时长）', () {
      expect(
        messageContentSummary(jsonEncode({'url': 'a.m4a', 'duration': 5}), 2),
        '[语音] 5s',
      );
    });

    test('语音无时长 → [语音]', () {
      expect(messageContentSummary(jsonEncode({'url': 'a.m4a'}), 2), '[语音]');
    });

    test('文件 → [文件] 文件名', () {
      expect(
        messageContentSummary(
          jsonEncode({'fileName': '报告.pdf', 'fileSize': 1024}),
          6,
        ),
        '[文件] 报告.pdf',
      );
    });

    test('文件兼容 name 字段', () {
      expect(messageContentSummary(jsonEncode({'name': 'a.zip'}), 6), '[文件] a.zip');
    });

    test('位置 → [位置] 地址', () {
      expect(
        messageContentSummary(
          jsonEncode({'address': '北京市朝阳区', 'lat': 39.9, 'lng': 116.4}),
          3,
        ),
        '[位置] 北京市朝阳区',
      );
    });

    test('链接 → [链接] 标题', () {
      expect(
        messageContentSummary(
          jsonEncode({'title': 'Flutter 文档', 'url': 'https://flutter.dev'}),
          8,
        ),
        '[链接] Flutter 文档',
      );
    });

    test('聊天记录 → [聊天记录] N条消息', () {
      expect(
        messageContentSummary(
          jsonEncode({'title': '聊天记录', 'msgCount': 3, 'messages': []}),
          11,
        ),
        '[聊天记录] 3条消息',
      );
    });

    test('视频 → [视频]', () {
      expect(messageContentSummary(jsonEncode({'url': 'a.mp4'}), 5), '[视频]');
    });

    test('表情 → [表情]', () {
      expect(messageContentSummary(jsonEncode({'url': 'e.png'}), 7), '[表情]');
    });

    test('未知类型 → 兜底 [消息]', () {
      expect(messageContentSummary('{}', 999), '[消息]');
    });
  });

  group('mergeForwardItemType 兼容三种 key', () {
    test('服务端 msgFormat', () {
      expect(mergeForwardItemType({'content': 'x', 'msgFormat': 4}), 4);
    });

    test('客户端本地构造 msgType', () {
      expect(mergeForwardItemType({'content': 'x', 'msgType': 2}), 2);
    });

    test('历史 type 字段', () {
      expect(mergeForwardItemType({'content': 'x', 'type': 6}), 6);
    });

    test('缺失 → 按文本 1', () {
      expect(mergeForwardItemType({'content': 'x'}), 1);
    });
  });

  group('mergeForwardItemSummary', () {
    test('图片条目 → 昵称: [图片]（不泄漏 JSON）', () {
      final msg = {
        'nickname': '张三',
        'content': jsonEncode({'url': 'a.png'}),
        'msgFormat': 4,
      };
      expect(mergeForwardItemSummary(msg), '张三: [图片]');
    });

    test('文本条目 → 昵称: 原文', () {
      expect(
        mergeForwardItemSummary({'nickname': '李四', 'content': '早上好'}),
        '李四: 早上好',
      );
    });
  });

  group('messageVideoUrl（CH7W-050 收尾：预览页视频可点播）', () {
    test('视频取 url 源文件', () {
      expect(
        messageVideoUrl(jsonEncode({'url': 'v.mp4', 'thumbnail': 't.jpg'}), 5),
        'v.mp4',
      );
    });

    test('视频无 url 回落 fileUrl', () {
      expect(messageVideoUrl(jsonEncode({'fileUrl': 'f.mp4'}), 5), 'f.mp4');
    });

    test('图片类型 → null（视频专用，不走播放通道）', () {
      expect(messageVideoUrl(jsonEncode({'url': 'o.png'}), 4), isNull);
    });

    test('非法 JSON → null', () {
      expect(messageVideoUrl('not-json', 5), isNull);
    });
  });

  group('messageOriginalImageUrl（CH7W-050 补刀：全屏必须看原图而非缩略图）', () {
    test('图片取 url 原图（thumbnail 是低清预览，放大必须有它）', () {
      expect(
        messageOriginalImageUrl(jsonEncode({'url': 'o.png', 'thumbnail': 't.jpg'}), 4),
        'o.png',
      );
    });

    test('图片无 url 回落 fileUrl', () {
      expect(messageOriginalImageUrl(jsonEncode({'fileUrl': 'f.png'}), 4), 'f.png');
    });

    test('视频类型 → null（视频走播放通道不经查看器）', () {
      expect(messageOriginalImageUrl(jsonEncode({'url': 'v.mp4'}), 5), isNull);
    });

    test('非法 JSON → null', () {
      expect(messageOriginalImageUrl('not-json', 4), isNull);
    });
  });

  group('messageMediaThumbUrl', () {
    test('图片优先缩略图', () {
      expect(
        messageMediaThumbUrl(jsonEncode({'thumbnailUrl': 't.png', 'url': 'o.png'}), 4),
        't.png',
      );
    });

    test('图片无缩略图回落 url', () {
      expect(messageMediaThumbUrl(jsonEncode({'url': 'o.png'}), 4), 'o.png');
    });

    test('非图片 → null', () {
      expect(messageMediaThumbUrl(jsonEncode({'url': 'a'}), 1), isNull);
    });
  });
}
