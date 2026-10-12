import 'package:flutter_test/flutter_test.dart';

import 'package:xzll_im_flutter_client/models/assistant/assistant_models.dart';

void main() {
  // 2026-10-03 10:00（本地时区）毫秒时间戳
  final ts = DateTime(2026, 10, 3, 10).millisecondsSinceEpoch;

  group('AssistantCitation.humanLabel（E-UX 引用人话化）', () {
    test('素材齐全 → 「10月3日 小周：人均预算120」', () {
      final c = AssistantCitation(
        msgId: '7001', msgCreateTime: ts,
        fromNickname: '小周', summary: '人均预算120',
      );
      expect(c.humanLabel(), '10月3日 小周：人均预算120');
    });

    test('昵称缺失 → null（调用方回退「依据 N」）', () {
      final c = AssistantCitation(msgId: '7001', msgCreateTime: ts,
          fromNickname: '', summary: 'x');
      expect(c.humanLabel(), isNull);
    });

    test('摘要缺失 → null', () {
      final c = AssistantCitation(msgId: '7001', msgCreateTime: ts,
          fromNickname: '小周', summary: '');
      expect(c.humanLabel(), isNull);
    });

    test('时间缺失只省略日期段', () {
      final c = AssistantCitation(msgId: '7001', msgCreateTime: 0,
          fromNickname: '小周', summary: '已订门票');
      expect(c.humanLabel(), '小周：已订门票');
    });

    test('fromMap 兼容旧任务（无人话字段不崩）', () {
      final c = AssistantCitation.fromMap({'msgId': 7001, 'msgCreateTime': ts});
      expect(c.msgId, '7001');
      expect(c.humanLabel(), isNull);
    });
  });

  group('QaResult.shownText（展示版正文优先）', () {
    test('有 answer_display 用展示版', () {
      final r = QaResult.fromMap({
        'answer': '预算 120 [msg:7001]',
        'answer_display': '预算 120（10月3日 小周）',
        'sufficient': true,
      });
      expect(r.shownText, '预算 120（10月3日 小周）');
    });

    test('旧结果缺失回退 answer 原文', () {
      final r = QaResult.fromMap({'answer': '旧回答', 'sufficient': true});
      expect(r.shownText, '旧回答');
    });
  });
}
