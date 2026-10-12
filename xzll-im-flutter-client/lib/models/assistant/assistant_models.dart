/// 消息助手领域模型（第12章 CH12-A：个人总结）。
///
/// 与服务端契约对应 `docs/plans/im-message-assistant/api-contract-A.md`。
/// SSE 事件带 generation 与 seq：重连先收 snapshot（服务端已保存状态），
/// 客户端不得把不同 generation 的文本拼成一条答案。
library;

import 'dart:convert';

/// 任务状态（服务端 AssistantTask.status）
enum AssistantTaskStatus {
  accepted('ACCEPTED'),
  running('RUNNING'),
  succeeded('SUCCEEDED'),
  failed('FAILED'),
  cancelled('CANCELLED');

  const AssistantTaskStatus(this.value);
  final String value;

  static AssistantTaskStatus? tryParse(String? value) {
    for (final s in AssistantTaskStatus.values) {
      if (s.value == value) {
        return s;
      }
    }
    return null;
  }

  bool get isTerminal =>
      this == AssistantTaskStatus.succeeded ||
      this == AssistantTaskStatus.failed ||
      this == AssistantTaskStatus.cancelled;
}

/// SSE 事件类型：status / text_delta / result / error / snapshot
class AssistantEvent {
  const AssistantEvent({
    required this.type,
    required this.generation,
    required this.seq,
    this.data = const {},
  });

  factory AssistantEvent.parse(String eventType, String dataJson) {
    Map<String, dynamic> data = {};
    try {
      final decoded = jsonDecode(dataJson);
      if (decoded is Map<String, dynamic>) {
        data = decoded;
      }
    } on FormatException {
      // 非 JSON data 行按空数据处理，不让坏帧打断整个流
    }
    return AssistantEvent(
      type: eventType,
      generation: (data['generation'] as num?)?.toInt() ?? 0,
      seq: (data['seq'] as num?)?.toInt() ?? 0,
      data: data,
    );
  }

  final String type;
  final int generation;
  final int seq;
  final Map<String, dynamic> data;

  String? get delta => data['delta'] as String?;
  String? get statusValue => data['status'] as String?;
  String? get streamText => data['streamText'] as String?;
  Map<String, dynamic>? get resultPayload =>
      data['result'] is Map<String, dynamic>
          ? data['result'] as Map<String, dynamic>
          : null;
  String? get errorCode => data['code'] as String?;
  String? get errorMessage => data['message'] as String?;
}

/// 总结结果（服务端 result 字段）
class SummaryResult {
  const SummaryResult({
    required this.summary,
    required this.empty,
    this.inputs = const {},
  });

  factory SummaryResult.fromMap(Map<String, dynamic> map) {
    return SummaryResult(
      summary: (map['summary'] as String?) ?? '',
      empty: (map['empty'] as bool?) ?? false,
      inputs: map['inputs'] is Map<String, dynamic>
          ? map['inputs'] as Map<String, dynamic>
          : const {},
    );
  }

  final String summary;

  /// 空范围：服务端明确返回"没有可总结消息"，不是失败
  final bool empty;
  final Map<String, dynamic> inputs;

  /// 输入登记：文本条数/未处理非文本条数（结果可信度的一部分）
  int get textCount => (inputs['text_count'] as num?)?.toInt() ?? 0;
  int get nonTextCount => (inputs['non_text_count'] as num?)?.toInt() ?? 0;
}

/// 引用：可回看的原消息定位
class AssistantCitation {
  const AssistantCitation({
    required this.msgId,
    required this.msgCreateTime,
    this.fromNickname = '',
    this.summary = '',
    this.chatId = '',
  });

  factory AssistantCitation.fromMap(Map<String, dynamic> map) {
    return AssistantCitation(
      msgId: (map['msgId'] ?? '').toString(),
      msgCreateTime: (map['msgCreateTime'] as num?)?.toInt() ?? 0,
      // E-UX：人话素材（「10月3日 小周：人均预算120」）；旧任务无这些字段
      fromNickname: (map['fromNickname'] ?? '').toString(),
      summary: (map['summary'] ?? '').toString(),
      // M3：来源会话（scope=ALL 跨会话引用回跳；单会话任务为空=当前会话）
      chatId: (map['chatId'] ?? '').toString(),
    );
  }

  final String msgId;
  final int msgCreateTime;
  /// 发送者昵称（人话 pill 用；缺失回退「依据 N」）
  final String fromNickname;
  /// 原文摘要（服务端已截断）
  final String summary;
  /// 依据所在会话（跨会话回答非空；空=当前会话）
  final String chatId;

  /// pill 文案：「10月3日 小周：人均预算120」；素材不全回退 null（调用方回退「依据 N」）
  String? humanLabel() {
    if (fromNickname.isEmpty || summary.isEmpty) {
      return null;
    }
    final day = msgCreateTime > 0
        ? DateTime.fromMillisecondsSinceEpoch(msgCreateTime)
        : null;
    final dayText = day == null ? '' : '${day.month}月${day.day}日 ';
    return '$dayText$fromNickname：$summary';
  }
}

/// 问答结果（服务端 QUESTION 任务的 result 字段）
class QaResult {
  const QaResult({
    required this.answer,
    required this.sufficient,
    this.displayText,
    this.citations = const [],
    this.sources = const [],
    this.toolRounds = 0,
  });

  factory QaResult.fromMap(Map<String, dynamic> map) {
    final rawCitations = map['citations'];
    return QaResult(
      answer: (map['answer'] as String?) ?? '',
      // E-UX：展示版正文（行内引用已人话化）；缺失回退 answer 原文
      displayText: (map['answer_display'] as String?),
      sufficient: (map['sufficient'] as bool?) ?? false,
      citations: rawCitations is List
          ? rawCitations
              .whereType<Map>()
              .map((m) => AssistantCitation.fromMap(m.cast<String, dynamic>()))
              .toList()
          : const [],
      sources: (map['sources'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      toolRounds: (map['tool_rounds'] as num?)?.toInt() ?? 0,
    );
  }

  final String answer;
  /// 展示版正文（服务端已把 [msg:ID] 转为「（M月D日 昵称）」）
  final String? displayText;
  final bool sufficient;
  final List<AssistantCitation> citations;
  final List<String> sources;
  final int toolRounds;

  /// 展示用文本：优先人话版
  String get shownText =>
      (displayText == null || displayText!.isEmpty) ? answer : displayText!;
}

/// 任务视图（创建/查询响应 data）
class AssistantTaskInfo {
  const AssistantTaskInfo({
    required this.taskId,
    required this.status,
    this.result,
    this.resultRaw,
    this.usage,
    this.modelName,
    this.errorMsg,
  });

  factory AssistantTaskInfo.fromMap(Map<String, dynamic> map) {
    final rawResult = map['result'];
    return AssistantTaskInfo(
      taskId: (map['taskId'] as String?) ?? '',
      status: (map['status'] as String?) ?? 'ACCEPTED',
      result: rawResult is Map<String, dynamic>
          ? SummaryResult.fromMap(rawResult)
          : null,
      // F04：保留原始 result——问答(answer/citations)与待办(drafts)的回源分流需要
      resultRaw: rawResult is Map<String, dynamic> ? rawResult : null,
      usage: map['usage'],
      modelName: map['modelName'] as String?,
      errorMsg: map['errorMsg'] as String?,
    );
  }

  final String taskId;
  final String status;
  final SummaryResult? result;
  /// 服务端原始 result（未按 SummaryResult 强转）；按任务类型分流恢复用
  final Map<String, dynamic>? resultRaw;
  final Object? usage;
  final String? modelName;
  final String? errorMsg;

  AssistantTaskStatus? get parsedStatus => AssistantTaskStatus.tryParse(status);
}
