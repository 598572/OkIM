import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart'
    show ScrollController, TextEditingController, WidgetsBinding;
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/assistant/assistant_models.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/network/assistant_api.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_logic.dart';
import 'package:xzll_im_flutter_client/services/assistant_sse_client.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';

/// 面板阶段
enum AssistantPhase { idle, creating, streaming, done, failed, cancelled }

/// 面板模式（B 批问答、C 批待办）
enum AssistantMode { summary, question, todos }

/// 一轮问答（面板内助手会话）
class QaTurn {
  QaTurn(this.question, {int? createdAtMs}) : createdAtMs = createdAtMs;
  final String question;
  final RxString answer = ''.obs;
  final RxList<AssistantCitation> citations = <AssistantCitation>[].obs;
  final RxBool done = false.obs;
  final RxBool sufficient = true.obs;
  /// 该轮被用户取消——终态可见（真机实锤：取消后一直显示「…」像卡住）
  final RxBool cancelled = false.obs;
  /// 历史轮次创建时间（非空=来自历史记录，视图显示时间小字）
  final int? createdAtMs;
  /// F01：该轮是否已记入追问历史（防 result 与 SUCCEEDED 双路径重复记入）
  bool remembered = false;
}

// 注：round-2 曾有的 QaTurn.toHistory()（只发 role/content）已删除——
// 实际发送路径是 AssistantPanelLogic._rememberTurnHistory（round-3 修复）。

/// 个人助手面板逻辑（A/B 批：范围总结 + 带引用问答）。
///
/// 测试可注入 API 与 SSE 客户端（默认走 GetX/单例），与 ChatLogic 同范式。
/// 事件纪律：不同 generation 的文本不得拼接——重连快照/重试会重置已展示文本。
class AssistantPanelLogic extends GetxController {
  AssistantPanelLogic({
    required this.chatId,
    AssistantApi? api,
    AssistantSseClient? sseClient,
    Conversation? Function(String chatId)? conversationResolver,
  }) : _api = api ?? AssistantApi(),
       _sse = sseClient ?? AssistantSseClient(),
       _conversationResolver = conversationResolver;

  /// 测试注入用：按 chatId 解析会话（默认从会话列表取，见 _findConversationByChatId）
  Conversation? Function(String chatId)? _conversationResolver;

  /// 宿主/测试注入会话解析器（openCitation 跨会话定位用）
  // ignore: avoid_setters_without_getters
  set testConversationResolver(Conversation? Function(String chatId)? resolver) =>
      _conversationResolver = resolver;

  final String chatId;
  final AssistantApi _api;
  final AssistantSseClient _sse;

  /// M3 通用助手形态：chatId 为空 = 跨会话聚合（scope=ALL 提问 + 全局待办；
  /// 总结/提取仍锚定单会话，视图隐藏对应入口）
  bool get isScopeAll => chatId.isEmpty;

  final Rx<AssistantPhase> phase = AssistantPhase.idle.obs;
  final Rx<AssistantMode> mode = AssistantMode.summary.obs;
  final RxList<AssistantRange> ranges = <AssistantRange>[].obs;
  final RxInt selectedRange = 2.obs; // 默认近3天
  final RxString streamedText = ''.obs;
  final Rxn<SummaryResult> result = Rxn<SummaryResult>();
  final Rxn<String> errorMessage = Rxn<String>();
  final Rxn<String> modelName = Rxn<String>();

  // B 批：问答
  final RxList<QaTurn> qaTurns = <QaTurn>[].obs;
  final List<Map<String, dynamic>> _qaHistory = [];
  final TextEditingController questionController = TextEditingController();

  /// E-UX（作者反馈）：问答列表自动跟随——新轮次/流式增量时滚到底部；
  /// 用户向上翻离底部超过 [autoFollowThreshold] 则停止打扰，回到底部附近恢复跟随
  final ScrollController qaListController = ScrollController();
  static const double autoFollowThreshold = 240;
  bool _autoFollow = true;
  bool _scrollScheduled = false;

  void _onQaListScrolled() {
    final c = qaListController;
    if (!c.hasClients) return;
    final atBottom =
        c.position.maxScrollExtent - c.offset <= autoFollowThreshold;
    _autoFollow = atBottom;
  }

  void _scheduleQaAutoScroll({bool force = false}) {
    if (_scrollScheduled) return;
    if (!force && !_autoFollow) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      final c = qaListController;
      if (!c.hasClients) return;
      c.jumpTo(c.position.maxScrollExtent);
      _autoFollow = true;
    });
  }

  // C 批：待办候选与个人待办
  final RxList<Map<String, dynamic>> drafts = <Map<String, dynamic>>[].obs;
  final RxBool draftsEmptyNote = false.obs;
  final RxList<Map<String, dynamic>> todos = <Map<String, dynamic>>[].obs;

  // E-UX：历史记录（面板打开即铺出之前的问答与总结，不再"打开就是空白"）
  final RxBool historyLoaded = false.obs;
  /// 总结结果来自历史时显示的角标（如「历史 · 10月7日 09:34」）；新总结开始即清空
  final RxString summaryBadge = ''.obs;

  // M1-d：最近一次提取任务的只读回看（候选+时间）；确认保存仍需重新提取
  final RxList<Map<String, dynamic>> lastExtractionDrafts =
      <Map<String, dynamic>>[].obs;
  final RxString lastExtractionTime = ''.obs;
  final RxBool showLastExtraction = false.obs;

  AssistantTaskInfo? _task;
  QaTurn? _activeTurn;
  StreamSubscription<AssistantEvent>? _subscription;
  int _shownGeneration = 0;
  int _retries = 0;
  bool _closed = false; // onClose 后禁止重连定时器复活订阅
  /// F04：本任务的结果是否已随事件应用（result/snapshot 任一路径）。
  /// 终态到达时未应用 → 回源任务表；旧任务的 result 不得阻挡新任务回源。
  bool _resultApplied = false;
  /// F04：当前任务类型（面板发起时已知）——终态回源与本地收尾按类型分流
  String _activeTaskType = 'SUMMARY';
  /// R0-3：客户端请求代次——发起新请求（ask/总结/待办）或取消时即递增。
  /// createTask 等待期间 _task 仍持旧 ID，仅靠 taskId 身份检查拦不住旧响应；
  /// 所有异步链路（创建/回源/轮询/SSE/重连/错误回调）携带发起时代次，
  /// await 返回后代次已变即整体丢弃——不等服务器返回新 ID 才隔离。
  int _epoch = 0;
  static const int _maxRetries = 3;

  /// 问答模式下把文本路由到当前轮次；总结模式写面板级 streamedText
  void _appendText(String text) {
    streamedText.value += text;
    _activeTurn?.answer.value = streamedText.value;
  }

  void _resetText() {
    streamedText.value = '';
    _activeTurn?.answer.value = '';
  }

  /// 快照语义：整体替换（不逐 Token 回放）
  void _replaceText(String text) {
    streamedText.value = text;
    _activeTurn?.answer.value = text;
    // E-UX：流式增量跟随滚动（用户上翻则不打扰）
    _scheduleQaAutoScroll();
  }

  bool get isBusy =>
      phase.value == AssistantPhase.creating ||
      phase.value == AssistantPhase.streaming;

  @override
  void onInit() {
    super.onInit();
    ranges.assignAll(AssistantRange.presets());
    if (isScopeAll) {
      // M3 通用形态：默认落在提问 tab（无固定会话，总结不可用）
      mode.value = AssistantMode.question;
    }
    qaListController.addListener(_onQaListScrolled);
    // E-UX：新轮次（提问/回填历史）强制滚到底部，新内容一眼可见
    ever(qaTurns, (_) => _scheduleQaAutoScroll(force: true));
    loadHistory(); // E-UX：打开面板即回填历史问答与最近总结（失败静默，不影响新操作）
    refreshTodos(); // 待办 tab 徽标数就绪（查看全部图标上的未完成数）
  }

  /// 拉取本人本会话的历史任务：QUESTION 重建为只读轮次（含进追问上下文），
  /// 最近一次 SUMMARY 预填总结视图（带「历史 · 时间」角标）。仅在本面板生命周期执行一次。
  Future<void> loadHistory() async {
    if (historyLoaded.value) return;
    historyLoaded.value = true;
    try {
      final items = await _api.listHistory(chatId: chatId);
      // ---- 问答历史：按时间正序重建（最多 10 轮），并计入追问上下文 ----
      // round-5 修复：先按时间倒序取**最新** 10 轮，再反转成正序遍历。
      // 原实现 sort 正序后 take(10) 实际取到最旧的 10 轮——问答总数超过 10
      // 之后最新轮次永远回填不出来（服务端 /history 本身是 createdAt 倒序）。
      final qaItems = items
          .where((t) => (t['taskType'] ?? '').toString() == 'QUESTION')
          .toList()
        ..sort((a, b) =>
            ((b['createdAtMs'] as num?) ?? 0).compareTo(((a['createdAtMs'] as num?) ?? 0)));
      final qaRecent = qaItems.take(10).toList()
        ..sort((a, b) =>
            ((a['createdAtMs'] as num?) ?? 0).compareTo(((b['createdAtMs'] as num?) ?? 0)));
      for (final t in qaRecent) {
        final raw = t['result'];
        if (raw is! Map) continue;
        final qa = QaResult.fromMap(raw.cast<String, dynamic>());
        final question = (t['question'] as String?) ?? '';
        if (question.isEmpty || qa.answer.isEmpty) continue;
        final turn = QaTurn(question, createdAtMs: (t['createdAtMs'] as num?)?.toInt());
        turn.answer.value = qa.shownText;
        turn.citations.addAll(qa.citations);
        turn.done.value = true;
        turn.remembered = true; // 不会被 _rememberTurnHistory 重复记忆（下面手工入列）
        qaTurns.add(turn);
        _qaHistory.add({'role': 'user', 'content': question});
        _qaHistory.add({
          'role': 'assistant',
          'content': qa.shownText,
          if (qa.citations.isNotEmpty)
            'citations': qa.citations.map((c) => c.msgId).toList(),
          if ((t['taskId'] ?? '').toString().isNotEmpty) 'taskId': t['taskId'].toString(),
        });
      }
      if (_qaHistory.length > 12) {
        _qaHistory.removeRange(0, _qaHistory.length - 12);
      }
      // ---- 总结历史：最近一次成功的总结预填（仅当当前无结果时） ----
      final summaryItems = items
          .where((t) => (t['taskType'] ?? '').toString() == 'SUMMARY')
          .toList()
        ..sort((a, b) =>
            ((b['createdAtMs'] as num?) ?? 0).compareTo(((a['createdAtMs'] as num?) ?? 0)));
      for (final t in summaryItems) {
        final raw = t['result'];
        if (raw is! Map) continue;
        final sr = SummaryResult.fromMap(raw.cast<String, dynamic>());
        if (sr.summary.isEmpty) continue;
        result.value ??= sr;
        final ms = (t['createdAtMs'] as num?)?.toInt();
        if (ms != null) {
          final d = DateTime.fromMillisecondsSinceEpoch(ms);
          summaryBadge.value = '历史总结 · @month月@day日 @time'.trParams({
            'month': '${d.month}',
            'day': '${d.day}',
            'time':
                '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}',
          });
        }
        // 直接以完成态呈现上次总结（而不是空态+开始按钮），像打开对话就看到上文
        if (phase.value == AssistantPhase.idle) {
          phase.value = AssistantPhase.done;
        }
        break;
      }
      // ---- M1-d 提取历史：最近一次 EXTRACT_TODOS 的候选只读回看 ----
      final extractItems = items
          .where((t) => (t['taskType'] ?? '').toString() == 'EXTRACT_TODOS')
          .toList()
        ..sort((a, b) => ((b['createdAtMs'] as num?) ?? 0)
            .compareTo(((a['createdAtMs'] as num?) ?? 0)));
      for (final t in extractItems) {
        final raw = t['result'];
        if (raw is! Map) continue;
        final draftsJson = (raw['drafts'] as List?) ?? const [];
        final list = draftsJson
            .whereType<Map>()
            .map((m) => m.cast<String, dynamic>())
            .where((d) => ((d['item'] ?? '') as String?)?.isNotEmpty ?? false)
            .toList();
        if (list.isEmpty) continue;
        lastExtractionDrafts.assignAll(list);
        final ms = (t['createdAtMs'] as num?)?.toInt();
        if (ms != null) {
          final d = DateTime.fromMillisecondsSinceEpoch(ms);
          lastExtractionTime.value = '@month月@day日 @time'.trParams({
            'month': '${d.month}',
            'day': '${d.day}',
            'time':
                '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}',
          });
        }
        break;
      }
    } catch (_) {
      // 历史拉取失败不打断面板：打开仍可发起新总结/提问
    }
  }

  @override
  void onClose() {
    // 置关闭标志：挂起的重连定时器不得复活订阅；代次递增使在途异步全部失效
    _closed = true;
    _epoch += 1;
    _subscription?.cancel();
    questionController.dispose();
    qaListController.dispose();
    super.onClose();
  }

  void selectRange(int index) {
    if (!isBusy && index >= 0 && index < ranges.length) {
      selectedRange.value = index;
    }
  }

  void switchMode(AssistantMode m) {
    if (!isBusy) {
      mode.value = m;
    }
  }

  /// 提问（B 批）：QUESTION 任务；同屏内多轮追问带上助手会话历史。
  /// M3：通用形态（chatId 空）按 scope=ALL 跨会话聚合提问。
  Future<void> ask(String question) async {
    final q = question.trim();
    if (q.isEmpty || isBusy) {
      return;
    }
    final turn = QaTurn(q);
    qaTurns.add(turn);
    _activeTurn = turn;
    phase.value = AssistantPhase.creating;
    errorMessage.value = null;
    streamedText.value = '';
    _resultApplied = false; // F04：新任务状态按类型隔离，旧 result 不阻挡回源
    _activeTaskType = 'QUESTION';
    _retries = 0;
    // R0-3：发起即切换请求归属——创建等待期内旧任务的所有迟到响应按代次丢弃
    final epoch = ++_epoch;
    try {
      final task = await _api.createTask(
        clientRequestId: _newRequestId(),
        chatId: chatId,
        scope: isScopeAll ? 'ALL' : null,
        taskType: 'QUESTION',
        question: q,
        history: _qaHistory.isEmpty ? null : List.of(_qaHistory),
        rangeStartMs: 0, // 问答边界由授权与任务上界决定，不按范围截断
        rangeEndMs: DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch,
      );
      if (_closed || epoch != _epoch) {
        return; // 等待期间已取消/关闭/再次发起：本次创建响应整体丢弃
      }
      _task = task;
      modelName.value = task.modelName;
      await _subscribe(task.taskId);
    } on AssistantApiException catch (e) {
      if (_closed || epoch != _epoch) {
        return;
      }
      phase.value = AssistantPhase.failed;
      errorMessage.value = e.message;
      turn.done.value = true;
      turn.sufficient.value = false;
      turn.answer.value = e.message;
    } catch (e) {
      if (_closed || epoch != _epoch) {
        return;
      }
      phase.value = AssistantPhase.failed;
      errorMessage.value = '创建任务失败，请稍后重试'.tr;
      turn.done.value = true;
      turn.sufficient.value = false;
      turn.answer.value = '创建任务失败，请稍后重试'.tr;
    }
  }

  /// 引用回看（M3 支持跨会话）：面板在聊天页内且引用属于当前会话 → 原地定位；
  /// 引用属于其他会话 / 当前在通用助手页（无聊天页栈）→ 切换到目标会话后定位
  /// （锚点拉取兜底远历史；找不到目标会话时提示，不静默丢弃）。
  void openCitation(String msgId, {String? chatId}) {
    if (msgId.isEmpty) {
      return;
    }
    ChatLogic? chatLogic;
    try {
      chatLogic = Get.find<ChatLogic>();
    } catch (_) {
      chatLogic = null;
    }
    final currentChat = chatLogic?.conversation.chatId ?? '';
    final sameChatInChatPage = chatLogic != null &&
        (chatId == null || chatId.isEmpty || chatId == currentChat);
    if (sameChatInChatPage) {
      Get.back(); // 先关面板，聊天页在栈下方
      chatLogic!.jumpToMessage(msgId);
      return;
    }
    // 目标会话：引用带 chatId 时按会话定位；不带（异常路径）无处可去
    final target =
        (chatId != null && chatId.isNotEmpty) ? _findConversationByChatId(chatId) : null;
    Get.back(); // 关面板（或退出智能助手页）
    if (target == null) {
      OkToast.showToast(
          '该依据来自其他会话，可在会话列表中找到对应会话查看'.tr);
      return;
    }
    // P1-2 修复（独立复核 2026-10-07）：Get.offAndToNamed 的 Future 在目标页
    // **退出**时才完成——await 后再定位永远迟到（独立 widget 反例：目标页可见
    // 但 jump 调用 0 次）。改为复用收藏跳转机制：设置 jumpToMsgId，目标
    // ChatLogic onInit 在历史就绪后自动消费定位（jumpToMessage 居中+高亮，
    // 锚点拉取兜底远历史）。
    target.jumpToMsgId = msgId;
    Get.offAndToNamed(RouterName.chat, arguments: target);
  }

  Conversation? _findConversationByChatId(String chatId) {
    final resolver = _conversationResolver;
    if (resolver != null) {
      return resolver(chatId); // 测试/特殊宿主注入
    }
    try {
      for (final c in Get.find<ConversationLogic>().conversationList) {
        if ((c.chatId ?? '') == chatId) {
          return c;
        }
      }
    } catch (_) {
      // 会话列表不可用（极端时序）：按未找到处理
    }
    return null;
  }

  /// 提取待办候选（C 批）：EXTRACT_TODOS 任务；候选只在面板展示，确认后才落库
  Future<void> extractTodos() async {
    if (isBusy || ranges.isEmpty || chatId.isEmpty) {
      return;
    }
    final range = ranges[selectedRange.value];
    phase.value = AssistantPhase.creating;
    errorMessage.value = null;
    drafts.clear();
    draftsEmptyNote.value = false;
    _resultApplied = false; // F04：总结完成后的待办任务同样独立回源
    _activeTaskType = 'EXTRACT_TODOS';
    _retries = 0;
    final epoch = ++_epoch; // R0-3：发起即切换请求归属
    try {
      final task = await _api.createTask(
        clientRequestId: _newRequestId(),
        chatId: chatId,
        taskType: 'EXTRACT_TODOS',
        rangeStartMs: range.startMs,
        rangeEndMs: range.endMs,
      );
      if (_closed || epoch != _epoch) {
        return;
      }
      _task = task;
      await _subscribe(task.taskId);
    } on AssistantApiException catch (e) {
      if (_closed || epoch != _epoch) {
        return;
      }
      phase.value = AssistantPhase.failed;
      errorMessage.value = e.message;
    } catch (e) {
      if (_closed || epoch != _epoch) {
        return;
      }
      phase.value = AssistantPhase.failed;
      errorMessage.value = '创建任务失败，请稍后重试'.tr;
    }
  }

  /// 确认保存候选（C 批）：Java 校验归属+幂等后落库，并刷新待办列表
  Future<String> confirmTodo(Map<String, dynamic> draft, String editedItem) async {
    final taskId = _task?.taskId;
    if (taskId == null) {
      return '任务状态失效，请重新提取'.tr;
    }
    try {
      final data = await _api.confirmTodo(
        taskId: taskId,
        draftId: (draft['draft_id'] ?? '').toString(),
        item: editedItem,
        evidenceMsgId: draft['evidence_msg_id']?.toString(),
        ownerEvidence: draft['owner_evidence']?.toString(),
      );
      await refreshTodos();
      if (data['conflict'] == true) {
        return (data['conflictMsg'] as String?) ?? '候选已保存为其他内容'.tr;
      }
      return '';
    } on AssistantApiException catch (e) {
      return e.message;
    } catch (_) {
      return '保存失败，请稍后重试'.tr;
    }
  }

  /// 刷新个人待办列表（仅本人）
  Future<void> refreshTodos() async {
    try {
      todos.assignAll(await _api.listTodos());
    } catch (_) {
      // 列表刷新失败不打断主流程
    }
  }

  /// M1-c：待办状态变更/编辑（DONE=完成 / CANCELLED=忽略 / REOPEN=撤销回待办 /
  /// EDIT=编辑内容）。返回空串=成功；否则为可读错误文案（toast 用）。
  Future<String> updateTodo(Map<String, dynamic> todo, String action,
      {String? item}) async {
    final todoId = (todo['id'] ?? todo['todoId'] ?? '').toString();
    try {
      await _api.updateTodo(todoId: todoId, action: action, item: item);
      await refreshTodos();
      return '';
    } on AssistantApiException catch (e) {
      return e.message;
    } catch (_) {
      return '操作失败，请稍后重试'.tr;
    }
  }

  /// 发起总结：新请求用新的 clientRequestId（重试=新任务；同键重放才是幂等复用）
  Future<void> startSummary() async {
    if (isBusy || ranges.isEmpty) {
      return;
    }
    if (chatId.isEmpty) {
      phase.value = AssistantPhase.failed;
      errorMessage.value = '会话无效，无法使用助手'.tr;
      return;
    }
    final range = ranges[selectedRange.value];
    phase.value = AssistantPhase.creating;
    errorMessage.value = null;
    result.value = null;
    streamedText.value = '';
    summaryBadge.value = ''; // 新总结开始：历史角标退场
    _resultApplied = false;
    _activeTaskType = 'SUMMARY';
    _retries = 0;
    final epoch = ++_epoch; // R0-3：发起即切换请求归属
    try {
      final task = await _api.createTask(
        clientRequestId: _newRequestId(),
        chatId: chatId,
        taskType: 'SUMMARY',
        rangeStartMs: range.startMs,
        rangeEndMs: range.endMs,
      );
      if (_closed || epoch != _epoch) {
        return;
      }
      _task = task;
      modelName.value = task.modelName;
      await _subscribe(task.taskId);
    } on AssistantApiException catch (e) {
      if (_closed || epoch != _epoch) {
        return;
      }
      phase.value = AssistantPhase.failed;
      errorMessage.value = e.message;
    } catch (e) {
      if (_closed || epoch != _epoch) {
        return;
      }
      phase.value = AssistantPhase.failed;
      errorMessage.value = '创建任务失败，请稍后重试'.tr;
    }
  }

  Future<void> cancel() async {
    _epoch += 1; // R0-3：取消即结束本次请求生命周期——挂起的创建/回源/轮询全部失效
    final taskId = _task?.taskId;
    _subscription?.cancel();
    _subscription = null;
    // 当前问答轮次标记取消——终态对用户可见，不得留在「…」假 streaming 态
    if (mode.value == AssistantMode.question && qaTurns.isNotEmpty) {
      qaTurns.last.cancelled.value = true;
    }
    if (taskId != null) {
      try {
        final task = await _api.cancelTask(taskId);
        if (task.parsedStatus == AssistantTaskStatus.cancelled) {
          phase.value = AssistantPhase.cancelled;
          return;
        }
      } catch (_) {
        // 取消接口失败也按已取消处理：本地不再等待
      }
    }
    phase.value = AssistantPhase.cancelled;
  }

  Future<void> _subscribe(String taskId) async {
    // R0-3：订阅回调携带发起时代次——创建窗口内旧订阅的迟到事件不串新轮次
    final epoch = _epoch;
    phase.value = AssistantPhase.streaming;
    await _subscription?.cancel();
    _subscription = _sse.subscribe(taskId).listen(
      (event) => _onEvent(event, epoch),
      onDone: () => _onStreamClosed(taskId, epoch),
      onError: (_) => _scheduleReconnect(taskId, epoch),
    );
  }

  /// 终态但结果未随事件应用：回源任务表（result 缺失/迟到/乱序、重连迟到的场景）。
  /// F04：问答回源必须填充原活动轮次（不留空回答旧轮、不新增"恢复回答"气泡），
  /// 待办恢复候选、总结恢复结果面板。
  ///
  /// round-4：[taskId] 显式捕获发起时的任务身份——await 返回后复核任务未被切换、
  /// 面板未关闭、未被取消，旧任务的迟到响应不得写入新问题的轮次；网络失败不再
  /// 静默按完成收尾，置失败态保留恢复路径。返回 true 表示结果已应用。
  /// R0-3：另复核请求代次——新 createTask 等待期间 _task 仍持旧 ID，taskId
  /// 检查拦不住；代次已变（用户已发起新请求/取消）即整体丢弃。
  Future<bool> _loadTaskFallback(String taskId) async {
    final epoch = _epoch;
    try {
      final fresh = await _api.getTask(taskId);
      // 异步返回后复核任务身份、请求代次与生命周期——期间用户已开新任务/取消/
      // 关闭面板时，旧响应整体丢弃（不写 _task、不填轮次、不记 history）
      if (_closed || epoch != _epoch || _task?.taskId != taskId
          || phase.value == AssistantPhase.cancelled) {
        return false;
      }
      _task = fresh;
      final raw = fresh.resultRaw;
      if (raw != null && raw.containsKey('answer')) {
        final qa = QaResult.fromMap(raw);
        final turn = _activeTurn;
        if (turn != null) {
          // 填充原问题对应的活动轮次（展示版正文），后续 history 使用恢复后的完整回答
          turn.answer.value = qa.shownText;
          turn.citations.assignAll(qa.citations);
          turn.done.value = true;
          turn.sufficient.value = qa.sufficient;
        } else {
          // 防御分支（问答回源只发生在 ask 生命周期内，理论不可达）：
          // 无活动轮次时以标注文案呈现，问题原文不在任务表（只有答案与引用）
          final restored = QaTurn('（会话恢复的回答）'.tr);
          restored.answer.value = qa.answer;
          restored.citations.addAll(qa.citations);
          restored.done.value = true;
          restored.sufficient.value = qa.sufficient;
          qaTurns.add(restored);
        }
        _rememberTurnHistory();
      } else if (raw != null && raw.containsKey('drafts')) {
        drafts.assignAll((raw['drafts'] as List? ?? [])
            .whereType<Map>()
            .map((m) => m.cast<String, dynamic>()));
        draftsEmptyNote.value = (raw['empty'] as bool?) ?? false;
      } else if (fresh.result != null) {
        result.value = fresh.result;
      }
      if (fresh.modelName != null) {
        modelName.value = fresh.modelName;
      }
      return true;
    } catch (_) {
      // round-4：回源失败不得静默按完成收尾（空回答+无错误=假成功）——
      // 置失败态保留重试路径（面板失败态有"重试"入口）
      if (!_closed && phase.value != AssistantPhase.cancelled
          && _task?.taskId == taskId) {
        phase.value = AssistantPhase.failed;
        errorMessage.value = '结果获取失败，请重试'.tr;
        _activeTurn?.done.value = true;
        _activeTurn?.sufficient.value = false;
      }
      return false;
    }
  }

  Future<void> _onEvent(AssistantEvent event, int epoch) async {
    // R0-3：旧订阅的迟到事件（创建窗口/取消后）不得写入当前轮次
    if (_closed || epoch != _epoch) {
      return;
    }
    switch (event.type) {
      case 'snapshot':
        // 重连快照：以服务端已保存状态重置展示（不逐 Token 回放）
        if (event.generation != _shownGeneration) {
          _resetText();
          _shownGeneration = event.generation;
        }
        _replaceText(event.streamText ?? streamedText.value);
        final resultPayload = event.resultPayload;
        if (resultPayload != null) {
          _applyResult(resultPayload);
          phase.value = AssistantPhase.done;
        }
        break;
      case 'text_delta':
        if (event.generation != _shownGeneration) {
          // 新执行代次：旧文本作废，重置再拼接
          _resetText();
          _shownGeneration = event.generation;
        }
        _appendText(event.delta ?? '');
        break;
      case 'result':
        final payload = event.resultPayload;
        if (payload != null) {
          _applyResult(payload);
        }
        if (event.generation != _shownGeneration) {
          _shownGeneration = event.generation;
        }
        phase.value = AssistantPhase.done;
        _subscription?.cancel();
        break;
      case 'error':
        errorMessage.value = event.errorMessage ?? '任务执行失败'.tr;
        phase.value = AssistantPhase.failed;
        _activeTurn?.done.value = true;
        _activeTurn?.sufficient.value = false;
        _subscription?.cancel();
        break;
      case 'status':
        final status = AssistantTaskStatus.tryParse(event.statusValue ?? '');
        if (status == AssistantTaskStatus.succeeded) {
          phase.value = AssistantPhase.done;
          _subscription?.cancel();
          if (_resultApplied) {
            // 结果已随事件应用：正常收尾当前轮次并记入追问历史
            _activeTurn?.done.value = true;
            _rememberTurnHistory();
          } else if (_activeTaskType == 'SUMMARY' && streamedText.value.isNotEmpty) {
            // F04：总结已有增量文本——本地收尾（inputs 元数据缺失可接受），
            // 不让终态展示阻塞在回源网络请求上
            result.value = SummaryResult(summary: streamedText.value, empty: false);
          } else {
            // F04：问答/待办必须回源拿权威结果（答案+引用 / 候选列表）。
            // round-4：仅在结果确实应用时才收尾当前轮次——回源期间任务被切换/
            // 取消/关闭时，迟到的响应整体丢弃，不得动新任务的轮次、状态与历史；
            // 回源网络失败时 _loadTaskFallback 内部置失败态（不静默假成功）
            final pendingTaskId = _task?.taskId;
            if (pendingTaskId != null) {
              final applied = await _loadTaskFallback(pendingTaskId);
              if (applied) {
                _activeTurn?.done.value = true;
              }
            }
          }
        } else if (status == AssistantTaskStatus.failed) {
          phase.value = AssistantPhase.failed;
          errorMessage.value ??= '任务执行失败'.tr;
          _activeTurn?.done.value = true;
          _subscription?.cancel();
        } else if (status == AssistantTaskStatus.cancelled) {
          phase.value = AssistantPhase.cancelled;
          _activeTurn?.done.value = true;
          _subscription?.cancel();
        } else if ((event.statusValue ?? '').startsWith('TOOL_ROUND')) {
          // 工具轮之后是新一轮答案：重置已展示文本，不跨轮拼接
          _resetText();
        }
        break;
      default:
        break;
    }
  }

  /// 结果路由：QUESTION→引用列表；EXTRACT_TODOS→候选；SUMMARY→面板结果
  void _applyResult(Map<String, dynamic> payload) {
    _resultApplied = true; // F04：result/snapshot 任一路径应用后终态不再回源
    if (payload.containsKey('answer')) {
      final qa = QaResult.fromMap(payload);
      final turn = _activeTurn;
      if (turn != null) {
        turn.answer.value = qa.shownText;
        turn.citations.assignAll(qa.citations);
        turn.done.value = true;
        turn.sufficient.value = qa.sufficient;
      }
      _rememberTurnHistory();
    } else if (payload.containsKey('drafts')) {
      final raw = payload['drafts'];
      drafts.assignAll(raw is List
          ? raw.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList()
          : <Map<String, dynamic>>[]);
      draftsEmptyNote.value = (payload['empty'] as bool?) ?? false;
    } else {
      result.value = SummaryResult.fromMap(payload);
    }
  }

  /// 把完成的问答轮记入助手会话历史（追问上下文，仅透传执行）。
  ///
  /// F01：assistant 条目必须携带 citations 与来源 taskId——服务端按 taskId
  /// 绑定可信旧任务（同用户+同会话+已保存结果）核验并以服务端存储重建正文，
  /// 无引用/无来源任务的历史回答会被整条剔除。同轮只记一次（result 与
  /// SUCCEEDED 双路径防重）。
  void _rememberTurnHistory() {
    final turn = _activeTurn;
    if (turn == null || turn.remembered) {
      return;
    }
    turn.remembered = true;
    _qaHistory.add({'role': 'user', 'content': turn.question});
    _qaHistory.add({
      'role': 'assistant',
      'content': turn.answer.value,
      if (turn.citations.isNotEmpty)
        'citations': turn.citations.map((c) => c.msgId).toList(),
      if (_task?.taskId.isNotEmpty == true) 'taskId': _task!.taskId,
    });
    if (_qaHistory.length > 12) {
      _qaHistory.removeRange(0, _qaHistory.length - 12);
    }
  }

  /// 流断开且任务未终态：退避重连（重新订阅拿快照续传）
  void _onStreamClosed(String taskId, int epoch) {
    if (epoch == _epoch && phase.value == AssistantPhase.streaming) {
      _scheduleReconnect(taskId, epoch);
    }
  }

  void _scheduleReconnect(String taskId, int epoch) {
    if (_closed || epoch != _epoch || phase.value != AssistantPhase.streaming) {
      return;
    }
    if (_retries >= _maxRetries) {
      // F04：重连耗尽 ≠ 任务失败——断流期间任务可能在服务端完成，
      // 转入慢速回源轮询，网络恢复后仍能拿到终态（不把可恢复的任务判死）
      _pollTaskTerminal(taskId);
      return;
    }
    _retries += 1;
    final delay = Duration(milliseconds: 800 * pow(2, _retries - 1).toInt());
    Future.delayed(delay, () {
      if (_closed || epoch != _epoch) {
        return; // R0-3：退避期间已开新请求/取消——旧任务重连链终止
      }
      if (phase.value == AssistantPhase.streaming) {
        _subscribe(taskId);
      } else if (phase.value == AssistantPhase.failed) {
        // 退避期间已转失败态：同样走回源轮询兜底
        _pollTaskTerminal(taskId);
      }
    });
  }

  /// F04：断流后的慢速终态轮询——按任务类型回源恢复（问答恢复轮次+引用/
  /// 待办恢复候选/总结恢复结果），网络未恢复则继续等待，用户可随时取消。
  /// round-4：每次响应返回后复核任务身份/取消/关闭——旧任务的轮询响应在
  /// 用户已开启新任务或取消后必须整体丢弃（不再继续轮询、不写任何状态）。
  void _pollTaskTerminal(String taskId) {
    final epoch = _epoch;
    Future.delayed(const Duration(seconds: 8), () async {
      // R0-3：轮询链携带发起时代次——已开新请求/取消则整链终止（不再发请求）
      if (_closed || epoch != _epoch
          || (phase.value != AssistantPhase.streaming
              && phase.value != AssistantPhase.failed)) {
        return;
      }
      try {
        final fresh = await _api.getTask(taskId);
        // await 返回后复核任务身份、代次与生命周期——期间已开新任务/取消/关闭则丢弃
        if (_closed || epoch != _epoch || _task?.taskId != taskId
            || phase.value == AssistantPhase.cancelled) {
          return;
        }
        final st = fresh.parsedStatus;
        if (st == AssistantTaskStatus.succeeded) {
          if (fresh.modelName != null) {
            modelName.value = fresh.modelName;
          }
          final applied = await _loadTaskFallback(taskId);
          if (!applied) {
            // 二次窗口（回源 getTask 期间）被切换/取消：丢弃，不覆盖新任务状态
            return;
          }
          phase.value = AssistantPhase.done;
          _activeTurn?.done.value = true;
          return;
        }
        if (st == AssistantTaskStatus.failed) {
          phase.value = AssistantPhase.failed;
          errorMessage.value = fresh.errorMsg ?? '任务执行失败'.tr;
          _activeTurn?.done.value = true;
          return;
        }
        if (st == AssistantTaskStatus.cancelled) {
          phase.value = AssistantPhase.cancelled;
          _activeTurn?.done.value = true;
          return;
        }
        _pollTaskTerminal(taskId); // 未终态：继续轮询
      } catch (_) {
        _pollTaskTerminal(taskId); // 网络仍未恢复：继续等待
      }
    });
  }

  /// 幂等键：每次新点击都是新任务；同一次点击内的网络重试由 Dio 层完成
  String _newRequestId() {
    final ts = DateTime.now().millisecondsSinceEpoch;
    return 'assist-$chatId-$ts-${identityHashCode(this) % 100000}';
  }
}
