import 'dart:convert';
import 'package:get/get.dart';

/// AI 回答卡（M2，msgFormat=21）：机器人群回答的自描述 content。
/// text=纯正文；citations=逐条人话依据（客户端渲染可点 pill，点击跳原消息）；
/// fallback=现状全文（正文+文字版依据行）。任何解析失败返回 null，
/// 调用方回退纯文本渲染（老数据/脏数据按现状显示，不崩）。
class AiAnswerCard {
  final String text;
  final List<AiAnswerCardCitation> citations;
  final String fallback;

  const AiAnswerCard({
    required this.text,
    required this.citations,
    required this.fallback,
  });

  static AiAnswerCard? tryParse(String content) {
    if (content.isEmpty || !content.startsWith('{')) return null;
    try {
      final data = jsonDecode(content);
      if (data is! Map<String, dynamic>) return null;
      final text = data['text'];
      if (text is! String || text.isEmpty) return null;
      final fallback = data['fallback'];
      final cites = <AiAnswerCardCitation>[];
      final rawCites = data['citations'];
      if (rawCites is List) {
        for (final c in rawCites) {
          final parsed = AiAnswerCardCitation.tryParse(c);
          if (parsed != null) cites.add(parsed);
        }
      }
      return AiAnswerCard(
        text: text,
        citations: cites,
        fallback: fallback is String ? fallback : '',
      );
    } catch (_) {
      return null;
    }
  }
}

/// 单条依据：msgId 用于跳转定位；day/nickname/summary 是人话标签素材。
class AiAnswerCardCitation {
  final String msgId;
  final String summary;
  final String nickname;
  final String day; // 「10月3日」，空=无时间素材

  const AiAnswerCardCitation({
    required this.msgId,
    required this.summary,
    required this.nickname,
    required this.day,
  });

  static AiAnswerCardCitation? tryParse(dynamic raw) {
    if (raw is! Map) return null;
    final msgId = raw['msgId']?.toString() ?? '';
    if (msgId.isEmpty) return null;
    return AiAnswerCardCitation(
      msgId: msgId,
      summary: raw['summary']?.toString() ?? '',
      nickname: raw['nickname']?.toString() ?? '',
      day: raw['day']?.toString() ?? '',
    );
  }

  /// pill 文案：「10月3日 小周「西门B口集合」」；素材缺失回退「依据 msgId」
  String get label {
    final who = [
      if (day.isNotEmpty) day,
      if (nickname.isNotEmpty) nickname,
    ].join(' ');
    if (summary.isEmpty && who.isEmpty) return '依据 @id'.trParams({'id': msgId});
    if (summary.isEmpty) return who;
    return who.isEmpty ? summary : '$who「$summary」';
  }
}
