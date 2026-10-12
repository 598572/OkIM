import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/assistant/assistant_panel_logic.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok_empty_state.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_markdown_text.dart';

/// 个人助手面板（A 批：当前会话范围总结）。
///
/// 只在面板内展示：个人结果仅本人可见，不向原会话发送任何消息。
/// 视觉照稿：docs/design/ch07-design-system.md（全部引用 OkTokens，禁止裸色）。
class AssistantPanelView extends GetView<AssistantPanelLogic> {
  const AssistantPanelView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // 顶栏回归全局规范（--ds-bg-nav 浅灰底 + --ds-text-1 黑字），不覆盖绿色；
      // M3 通用形态（无固定会话）标题显示「智能助手」
      appBar: AppBar(
        title: Text(controller.isScopeAll ? '智能助手'.tr : '消息助手'.tr),
        actions: [
          Obx(() {
            if (!controller.isBusy) {
              return const SizedBox.shrink();
            }
            return IconButton(
              icon: const Icon(Icons.close),
              tooltip: '取消任务'.tr,
              onPressed: controller.cancel,
            );
          }),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildModeSelector(),
            // 范围档位：总结/待办共用（提取待办同样按档位取数）
            Obx(() => controller.mode.value == AssistantMode.question
                ? const SizedBox.shrink()
                : _buildRangeSelector()),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  // ==================== 模式切换（微信风分段控件） ====================

  Widget _buildModeSelector() {
    return Obx(() {
      return Container(
        margin: const EdgeInsets.fromLTRB(
            OkSpacing.s16, OkSpacing.s12, OkSpacing.s16, OkSpacing.s4),
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: OkColors.bgPress,
          borderRadius: BorderRadius.circular(OkRadius.pill),
        ),
        child: Row(
          children: [
            // M3 通用形态（无固定会话）：总结锚定单会话，隐藏其入口
            for (final m in controller.isScopeAll
                ? AssistantMode.values.where((m) => m != AssistantMode.summary)
                : AssistantMode.values)
              _buildModeTab(m, controller.mode.value == m),
          ],
        ),
      );
    });
  }

  Widget _buildModeTab(AssistantMode m, bool selected) {
    final IconData icon;
    final String label;
    if (m == AssistantMode.summary) {
      icon = Icons.summarize;
      label = '总结'.tr;
    } else if (m == AssistantMode.question) {
      icon = Icons.question_answer;
      label = '提问'.tr;
    } else {
      icon = Icons.checklist;
      label = '待办'.tr;
    }
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => controller.switchMode(m),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected ? OkColors.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(OkRadius.pill),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: OkColors.textPrimary.withValues(alpha: 0.08),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon,
                  size: 16,
                  color: selected ? OkColors.primary : OkColors.tabInactive),
              const SizedBox(width: OkSpacing.s4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  height: 1,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: selected ? OkColors.primaryInk : OkColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ==================== 范围档位（总结/待办共用，胶囊 chip） ====================

  Widget _buildRangeSelector() {
    return Obx(() {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
            OkSpacing.s16, OkSpacing.s8, OkSpacing.s16, OkSpacing.s12),
        child: Wrap(
          spacing: OkSpacing.s8,
          runSpacing: OkSpacing.s8,
          children: [
            for (var i = 0; i < controller.ranges.length; i++)
              _buildRangeChip(controller.ranges[i].label, i),
          ],
        ),
      );
    });
  }

  Widget _buildRangeChip(String label, int i) {
    return Obx(() {
      final selected = controller.selectedRange.value == i;
      return GestureDetector(
        onTap: () => controller.selectRange(i),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? OkColors.primarySoft : OkColors.surface,
            borderRadius: BorderRadius.circular(OkRadius.pill),
            border: Border.all(
              color: selected ? OkColors.primary : OkColors.dividerStrong,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              height: 1,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected ? OkColors.primaryInk : OkColors.textSecondary,
            ),
          ),
        ),
      );
    });
  }

  Widget _buildBody() {
    return Obx(() {
      if (controller.mode.value == AssistantMode.question) {
        return _buildQuestionBody();
      }
      if (controller.mode.value == AssistantMode.todos) {
        return _buildTodosBody();
      }
      final phase = controller.phase.value;
      switch (phase) {
        case AssistantPhase.idle:
          return _buildIdle();
        case AssistantPhase.creating:
        case AssistantPhase.streaming:
          return _buildStreaming();
        case AssistantPhase.done:
          return _buildDone();
        case AssistantPhase.failed:
          return _buildFailed();
        case AssistantPhase.cancelled:
          return _buildCancelled();
      }
    });
  }

  // ==================== 问答（B 批） ====================

  Widget _buildQuestionBody() {
    return Column(
      children: [
        Expanded(child: _buildQaTurns()),
        const Divider(height: 1, color: OkColors.divider),
        _buildQuestionInput(),
      ],
    );
  }

  Widget _buildQaTurns() {
    return Obx(() {
      if (controller.qaTurns.isEmpty) {
        return OkEmptyState(
          icon: Icons.question_answer,
          title: '询问当前会话里讨论过的内容'.tr,
          subtitle: '回答附带原消息依据，点击依据可回看原文'.tr,
        );
      }
      return ListView.builder(
        controller: controller.qaListController,
        padding: const EdgeInsets.all(OkSpacing.s16),
        itemCount: controller.qaTurns.length,
        itemBuilder: (context, index) {
          final turn = controller.qaTurns[index];
          // 历史第一条上方给一条分隔提示：明确「下面是新提问」的边界
          final showHistoryDivider = index == 0 && turn.createdAtMs != null;
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (showHistoryDivider)
              Padding(
                padding: const EdgeInsets.only(bottom: OkSpacing.s12),
                child: Center(
                  child: Text('—— 以下为此前的问答记录 ——'.tr,
                      style: const TextStyle(
                          fontSize: 11, color: OkColors.textTertiary)),
                ),
              ),
            _buildQaTurn(turn),
          ]);
        },
      );
    });
  }

  Widget _buildQaTurn(QaTurn turn) {
    return Obx(() => Padding(
          padding: const EdgeInsets.only(bottom: OkSpacing.s16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 问题气泡：--ds-primary-soft 底，尾角收小（照稿气泡惯例）
              Align(
                alignment: Alignment.centerRight,
                child: Container(
                  margin: const EdgeInsets.only(bottom: OkSpacing.s8),
                  padding: const EdgeInsets.symmetric(
                      horizontal: OkSpacing.s12, vertical: 10),
                  constraints: const BoxConstraints(maxWidth: 280),
                  decoration: BoxDecoration(
                    color: OkColors.primarySoft,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(OkRadius.r12),
                      topRight: Radius.circular(OkRadius.r12),
                      bottomLeft: Radius.circular(OkRadius.r12),
                      bottomRight: Radius.circular(OkRadius.r4),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(turn.question,
                          style: const TextStyle(
                              fontSize: 15,
                              height: 1.5,
                              color: OkColors.textPrimary)),
                      if (turn.createdAtMs != null) ...[
                        const SizedBox(height: 2),
                        Text(_formatTurnTime(turn.createdAtMs!),
                            style: const TextStyle(
                                fontSize: 10,
                                height: 1,
                                color: OkColors.textTertiary)),
                      ],
                    ],
                  ),
                ),
              ),
              // 回答卡：白底 r12 + hairline 描边
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(OkSpacing.s12),
                decoration: BoxDecoration(
                  color: OkColors.surface,
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(OkRadius.r4),
                    topRight: Radius.circular(OkRadius.r12),
                    bottomLeft: Radius.circular(OkRadius.r12),
                    bottomRight: Radius.circular(OkRadius.r12),
                  ),
                  border: Border.all(color: OkColors.divider),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (turn.cancelled.value && turn.answer.value.isEmpty)
                      Text('已取消'.tr,
                          style: const TextStyle(
                              fontSize: 13, color: OkColors.textTertiary))
                    else if (!turn.done.value && controller.isBusy)
                      Row(children: [
                        const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: OkColors.primary)),
                        const SizedBox(width: OkSpacing.s8),
                        Text(
                          turn.answer.value.isEmpty
                              ? '正在检索与生成…'.tr
                              : '生成中…'.tr,
                          style: const TextStyle(
                              fontSize: 12, color: OkColors.textSecondary),
                        ),
                      ])
                    else
                      OkMarkdownText(
                        turn.answer.value.isEmpty ? '…' : turn.answer.value,
                        baseStyle: const TextStyle(
                            fontSize: 15, height: 1.6, color: OkColors.textPrimary),
                      ),
                    if (turn.citations.isNotEmpty) ...[
                      const SizedBox(height: OkSpacing.s8),
                      Wrap(
                        spacing: OkSpacing.s8,
                        runSpacing: OkSpacing.s8,
                        children: [
                          for (var i = 0; i < turn.citations.length; i++)
                            _buildCitationPill(
                                // E-UX：人话 pill（「10月3日 小周：人均预算120」），
                                // 素材缺失回退「依据 N」
                                turn.citations[i].humanLabel() ??
                                    '依据 @n'.trParams({'n': '${i + 1}'}),
                                turn.citations[i].msgId,
                                // M3：跨会话回答的依据带来源会话，点击切换会话定位
                                chatId: turn.citations[i].chatId),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ));
  }

  /// 引用/依据 pill：primarySoft 底 + 链接图标 + primaryInk 字（照稿 chip 惯例）；
  /// [chatId] 非空且非当前会话时点击切换会话定位（M3 跨会话引用回跳）
  Widget _buildCitationPill(String label, String msgId, {String? chatId}) {
    return GestureDetector(
      onTap: () => controller.openCitation(msgId, chatId: chatId),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: OkColors.primarySoft,
          borderRadius: BorderRadius.circular(OkRadius.pill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.link, size: 12, color: OkColors.primaryInk),
            const SizedBox(width: OkSpacing.s4),
            // Wrap 会给 pill 传卡片最大宽约束；长人话标签（日期+昵称+摘要）必须
            // 可收缩省略，否则 RenderFlex 右溢出（真机 31px 实锤）
            Flexible(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 11,
                      height: 1,
                      fontWeight: FontWeight.w500,
                      color: OkColors.primaryInk)),
            ),
          ],
        ),
      ),
    );
  }

  /// 历史轮次时间小字（M月d日 HH:mm）
  String _formatTurnTime(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final hh = d.hour.toString().padLeft(2, '0');
    final mm = d.minute.toString().padLeft(2, '0');
    return '@month月@day日 @time'.trParams({
      'month': '${d.month}',
      'day': '${d.day}',
      'time': '$hh:$mm',
    });
  }

  Widget _buildQuestionInput() {
    return Container(
      color: OkColors.bgNav,
      padding: const EdgeInsets.fromLTRB(
          OkSpacing.s12, OkSpacing.s8, OkSpacing.s12, OkSpacing.s12),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller.questionController,
              enabled: !controller.isBusy,
              style: const TextStyle(fontSize: 15, color: OkColors.textPrimary),
              decoration: InputDecoration(
                // M3：通用形态提示跨会话语义
                hintText: controller.isScopeAll
                    ? '在我的全部会话中找答案…'.tr
                    : '询问本会话讨论过的内容…'.tr,
                hintStyle:
                    const TextStyle(fontSize: 14, color: OkColors.textTertiary),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: OkSpacing.s16, vertical: 11),
                filled: true,
                fillColor: OkColors.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(OkRadius.r8),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(OkRadius.r8),
                  borderSide: const BorderSide(color: OkColors.divider),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(OkRadius.r8),
                  borderSide: const BorderSide(color: OkColors.primary),
                ),
              ),
              onSubmitted: (_) => _submitQuestion(),
            ),
          ),
          const SizedBox(width: OkSpacing.s8),
          // 发送钮：36dp 主色圆，禁用降 --ds-primary-disabled
          Obx(() => GestureDetector(
                onTap: controller.isBusy ? null : _submitQuestion,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: controller.isBusy
                        ? OkColors.primaryDisabled
                        : OkColors.primary,
                    shape: BoxShape.circle,
                  ),
                  child:
                      const Icon(Icons.send, size: 17, color: OkColors.textInverse),
                ),
              )),
        ],
      ),
    );
  }

  void _submitQuestion() {
    final text = controller.questionController.text.trim();
    if (text.isEmpty) {
      return;
    }
    controller.questionController.clear();
    controller.ask(text);
  }

  // ==================== 待办（C 批） ====================

  Widget _buildTodosBody() {
    return Obx(() {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                OkSpacing.s16, OkSpacing.s4, OkSpacing.s16, OkSpacing.s4),
            // 主操作留实体按钮，次操作收图标钮——393dp 宽度下三文字钮必溢出（真机 12px 实锤）
            child: Row(children: [
              SizedBox(
                height: 36,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: OkColors.primary,
                    foregroundColor: OkColors.textInverse,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(OkRadius.r8),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: OkSpacing.s16),
                    textStyle: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  onPressed: controller.isBusy ? null : controller.extractTodos,
                  child: Text('从会话提取待办候选'.tr),
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: '刷新我的待办'.tr,
                icon: const Icon(Icons.refresh, size: 22),
                color: OkColors.primaryInk,
                onPressed: controller.refreshTodos,
              ),
              IconButton(
                tooltip: '查看全部待办（独立页）'.tr,
                icon: Obx(() {
                  final open = controller.todos
                      .where((t) => ((t['status'] ?? 'OPEN').toString()) == 'OPEN')
                      .length;
                  return Badge(
                    isLabelVisible: open > 0,
                    label: Text('$open'),
                    child: const Icon(Icons.playlist_add_check, size: 24),
                  );
                }),
                color: OkColors.primaryInk,
                onPressed: () => Get.toNamed(RouterName.assistantTodoList),
              ),
            ]),
          ),
          if (controller.isBusy)
            Padding(
              padding: const EdgeInsets.all(OkSpacing.s16),
              child: Row(children: [
                const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: OkColors.primary)),
                const SizedBox(width: OkSpacing.s8),
                Text('正在提取候选…'.tr,
                    style: const TextStyle(
                        fontSize: 13, color: OkColors.textSecondary)),
              ]),
            ),
          Expanded(
            child: controller.phase.value == AssistantPhase.failed &&
                    controller.drafts.isEmpty
                ? OkEmptyState(
                    icon: Icons.error_outline,
                    isError: true,
                    title: '提取失败'.tr,
                    subtitle: controller.errorMessage.value ?? '请稍后重试'.tr,
                    actionText: '重新提取'.tr,
                    onAction: controller.extractTodos,
                  )
                : controller.draftsEmptyNote.value && controller.drafts.isEmpty
                    ? OkEmptyState(
                        icon: Icons.checklist,
                        title: '指定范围内没有可提取的待办'.tr,
                        subtitle: '换个时间范围再试试，或先在会话里聊聊安排'.tr,
                      )
                    : ListView(
                    padding: const EdgeInsets.all(OkSpacing.s16),
                    children: [
                      if (controller.drafts.isNotEmpty) ...[
                        _buildSectionHeader('候选（确认后才会保存为待办）'.tr),
                        const SizedBox(height: OkSpacing.s8),
                        for (final d in controller.drafts) _buildDraftCard(d),
                      ],
                      if (controller.todos.isNotEmpty) ...[
                        _buildSectionHeader('我的待办'.tr),
                        const SizedBox(height: OkSpacing.s8),
                        for (final t in controller.todos) _buildTodoRow(t),
                      ],
                      if (controller.lastExtractionDrafts.isNotEmpty)
                        _buildLastExtractionSection(),
                    ],
                  ),
          ),
        ],
      );
    });
  }

  /// 区块小标题（13/600 --ds-text-2）
  Widget _buildSectionHeader(String text) {
    return Text(text,
        style: const TextStyle(
            fontSize: 13,
            height: 1.4,
            fontWeight: FontWeight.w600,
            color: OkColors.textSecondary));
  }

  Widget _buildDraftCard(Map<String, dynamic> draft) {
    final itemCtrl = TextEditingController(text: (draft['item'] as String?) ?? '');
    final deadlineCtrl = TextEditingController(
        text: draft['deadline'] == null ? '' : draft['deadline'].toString());
    OutlineInputBorder fieldBorder(Color c) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(OkRadius.r4),
          borderSide: BorderSide(color: c),
        );
    return Container(
      margin: const EdgeInsets.only(bottom: OkSpacing.s8),
      padding: const EdgeInsets.all(OkSpacing.s12),
      decoration: BoxDecoration(
        color: OkColors.surface,
        borderRadius: BorderRadius.circular(OkRadius.r8),
        border: Border.all(color: OkColors.divider),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(
            controller: itemCtrl,
            maxLines: 2,
            style: const TextStyle(
                fontSize: 14, height: 1.4, color: OkColors.textPrimary),
            decoration: InputDecoration(
                labelText: '事项（可编辑）'.tr,
                labelStyle:
                    const TextStyle(fontSize: 13, color: OkColors.textSecondary),
                isDense: true,
                border: fieldBorder(OkColors.divider),
                enabledBorder: fieldBorder(OkColors.divider),
                focusedBorder: fieldBorder(OkColors.primary))),
        const SizedBox(height: OkSpacing.s8),
        TextField(
            controller: deadlineCtrl,
            style: const TextStyle(
                fontSize: 14, height: 1.4, color: OkColors.textPrimary),
            decoration: InputDecoration(
                labelText: '期限（原文没有则留空，不补写）'.tr,
                labelStyle:
                    const TextStyle(fontSize: 13, color: OkColors.textSecondary),
                isDense: true,
                border: fieldBorder(OkColors.divider),
                enabledBorder: fieldBorder(OkColors.divider),
                focusedBorder: fieldBorder(OkColors.primary))),
        const SizedBox(height: OkSpacing.s8),
        Row(children: [
          if (draft['evidence_msg_id'] != null)
            _buildCitationPill(
                '回看 · 依据'.tr, draft['evidence_msg_id'].toString()),
          const Spacer(),
          SizedBox(
            height: 32,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: OkColors.primary,
                foregroundColor: OkColors.textInverse,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(OkRadius.r6),
                ),
                padding:
                    const EdgeInsets.symmetric(horizontal: OkSpacing.s12),
                textStyle:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              onPressed: () async {
                final msg =
                    await controller.confirmTodo(draft, itemCtrl.text.trim());
                if (msg.isNotEmpty) {
                  OkToast.showToast(msg, err: true);
                } else {
                  OkToast.showToast('已保存'.tr, showIcon: true);
                }
              },
              child: Text('确认保存'.tr),
            ),
          ),
        ]),
      ]),
    );
  }

  /// 待办行：白卡 + 状态图标 + 状态中文化 + ⋮ 操作菜单（M1-c 四能力，与独立待办页一致）
  Widget _buildTodoRow(Map<String, dynamic> todo) {
    final status = (todo['status'] as String?) ?? 'OPEN';
    final isOpen = status == 'OPEN';
    final statusLabel = status == 'OPEN'
        ? '待完成'.tr
        : status == 'DONE'
            ? '已完成'.tr
            : '已忽略'.tr;
    return Container(
      margin: const EdgeInsets.only(bottom: OkSpacing.s8),
      padding: const EdgeInsets.symmetric(
          horizontal: OkSpacing.s12, vertical: 6),
      decoration: BoxDecoration(
        color: OkColors.surface,
        borderRadius: BorderRadius.circular(OkRadius.r8),
        border: Border.all(color: OkColors.divider),
      ),
      child: Row(children: [
        Icon(
          switch (status) {
            'OPEN' => Icons.check_circle_outline,
            'DONE' => Icons.check_circle,
            _ => Icons.remove_circle_outline,
          },
          size: 20,
          color: isOpen ? OkColors.primary : OkColors.textTertiary,
        ),
        const SizedBox(width: OkSpacing.s8),
        Expanded(
          child: Text((todo['item'] as String?) ?? '',
              style: TextStyle(
                  fontSize: 15,
                  height: 1.4,
                  color: isOpen
                      ? OkColors.textPrimary
                      : OkColors.textSecondary)),
        ),
        const SizedBox(width: OkSpacing.s4),
        Text(statusLabel,
            style: const TextStyle(
                fontSize: 11, height: 1, color: OkColors.textTertiary)),
        _todoActionMenu(todo, status),
      ]),
    );
  }

  /// 待办行操作菜单（M1-c）：OPEN=完成/忽略/编辑；终态=撤销回待办
  Widget _todoActionMenu(Map<String, dynamic> todo, String status) {
    final isOpen = status == 'OPEN';
    return SizedBox(
      width: 26,
      height: 26,
      child: PopupMenuButton<String>(
        padding: EdgeInsets.zero,
        iconSize: 16,
        icon: const Icon(Icons.more_horiz, color: OkColors.textTertiary),
        tooltip: '待办操作'.tr,
        onSelected: (action) async {
          if (action == 'EDIT') {
            await _editTodoDialog(todo);
            return;
          }
          final err = await controller.updateTodo(todo, action);
          if (err.isEmpty) {
            OkToast.showToast('已更新'.tr, showIcon: true);
          } else {
            OkToast.showToast(err, err: true);
          }
        },
        itemBuilder: (_) => isOpen
            ? [
                PopupMenuItem(value: 'DONE', height: 40, child: Text('标记完成'.tr)),
                PopupMenuItem(value: 'CANCELLED', height: 40, child: Text('忽略'.tr)),
                PopupMenuItem(value: 'EDIT', height: 40, child: Text('编辑内容'.tr)),
              ]
            : [
                PopupMenuItem(value: 'REOPEN', height: 40, child: Text('撤销回待办'.tr)),
              ],
      ),
    );
  }

  /// M1-d 上次提取只读回看：折叠区展示最近一次提取任务的候选与时间。
  /// 确认保存仍需重新提取（服务端校验 draft 有效性，不复活确认语义）。
  Widget _buildLastExtractionSection() {
    return Obx(() {
      final expanded = controller.showLastExtraction.value;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SizedBox(height: OkSpacing.s16),
        InkWell(
          borderRadius: BorderRadius.circular(OkRadius.r8),
          onTap: () => controller.showLastExtraction.toggle(),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: OkSpacing.s8),
            child: Row(children: [
              Text(
                  '上次提取'.tr +
                      (controller.lastExtractionTime.value.isEmpty
                          ? ''
                          : ' · ${controller.lastExtractionTime.value}'),
                  style: const TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      fontWeight: FontWeight.w600,
                      color: OkColors.textSecondary)),
              const SizedBox(width: OkSpacing.s4),
              Icon(expanded ? Icons.expand_less : Icons.expand_more,
                  size: 18, color: OkColors.textSecondary),
              const Spacer(),
              Text('只读回看'.tr,
                  style: const TextStyle(
                      fontSize: 11, height: 1, color: OkColors.textTertiary)),
            ]),
          ),
        ),
        if (expanded)
          for (final d in controller.lastExtractionDrafts)
            Container(
              margin: const EdgeInsets.only(bottom: OkSpacing.s8),
              padding: const EdgeInsets.symmetric(
                  horizontal: OkSpacing.s12, vertical: 10),
              decoration: BoxDecoration(
                color: OkColors.surface,
                borderRadius: BorderRadius.circular(OkRadius.r8),
                border: Border.all(color: OkColors.divider),
              ),
              child: Row(children: [
                const Icon(Icons.history, size: 18, color: OkColors.textTertiary),
                const SizedBox(width: OkSpacing.s8),
                Expanded(
                  child: Text((d['item'] as String?) ?? '',
                      style: const TextStyle(
                          fontSize: 14, height: 1.4, color: OkColors.textSecondary)),
                ),
                if (((d['deadline'] ?? '') as String?)?.isNotEmpty ?? false) ...[
                  const SizedBox(width: OkSpacing.s8),
                  Text('期限 @deadline'
                      .trParams({'deadline': '${d['deadline']}'}),
                      style: const TextStyle(
                          fontSize: 11,
                          height: 1,
                          color: OkColors.textSecondary)),
                ],
              ]),
            ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.only(top: OkSpacing.s4),
            child: Text('回看仅为记录；确认保存请重新提取（服务端校验候选有效性）'.tr,
                style: const TextStyle(
                    fontSize: 11, height: 1.4, color: OkColors.textTertiary)),
          ),
      ]);
    });
  }

  /// 编辑待办内容（仅 OPEN；服务端校验状态）
  Future<void> _editTodoDialog(Map<String, dynamic> todo) async {    final itemCtrl = TextEditingController(text: (todo['item'] ?? '').toString());
    final saved = await Get.dialog<bool>(
      AlertDialog(
        title: Text('编辑待办'.tr),
        content: TextField(
          controller: itemCtrl,
          autofocus: true,
          maxLines: 3,
          maxLength: 500,
          decoration: InputDecoration(hintText: '待办内容'.tr),
        ),
        actions: [
          TextButton(
              onPressed: () => Get.back<bool>(result: false),
              child: Text('取消'.tr)),
          FilledButton(
              onPressed: () => Get.back<bool>(result: true),
              child: Text('保存'.tr)),
        ],
      ),
    );
    final text = itemCtrl.text.trim();
    if (saved == true && text.isNotEmpty) {
      final err =
          await controller.updateTodo(todo, 'EDIT', item: text);
      if (err.isEmpty) {
        OkToast.showToast('已更新'.tr, showIcon: true);
      } else {
        OkToast.showToast(err, err: true);
      }
    }
  }

  // ==================== 总结（A 批） ====================

  Widget _buildIdle() {
    return OkEmptyState(
      icon: Icons.auto_awesome,
      title: '总结当前会话的讨论'.tr,
      subtitle: '结果仅本人可见，不会发送到会话'.tr,
      actionText: '开始总结'.tr,
      onAction: controller.startSummary,
    );
  }

  Widget _buildStreaming() {
    return Padding(
      padding: const EdgeInsets.all(OkSpacing.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child:
                    CircularProgressIndicator(strokeWidth: 2, color: OkColors.primary),
              ),
              const SizedBox(width: OkSpacing.s8),
              Obx(() => Text(
                    controller.phase.value == AssistantPhase.creating
                        ? '正在创建任务…'.tr
                        : '正在总结…'.tr,
                    style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: OkColors.textPrimary),
                  )),
            ],
          ),
          const SizedBox(height: OkSpacing.s12),
          Expanded(
            child: SingleChildScrollView(
              child: Obx(() {
                final text = controller.streamedText.value;
                return Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(OkSpacing.s12),
                  decoration: BoxDecoration(
                    color: OkColors.surface,
                    borderRadius: BorderRadius.circular(OkRadius.r12),
                    border: Border.all(color: OkColors.divider),
                  ),
                  child: OkMarkdownText(
                    text.isEmpty ? '…' : text,
                    baseStyle: const TextStyle(
                        fontSize: 15, height: 1.6, color: OkColors.textPrimary),
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDone() {
    return Padding(
      padding: const EdgeInsets.all(OkSpacing.s16),
      child: SingleChildScrollView(
        child: Obx(() {
          final result = controller.result.value;
          final summary = result?.summary ?? controller.streamedText.value;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(OkSpacing.s12),
                decoration: BoxDecoration(
                  color: OkColors.surface,
                  borderRadius: BorderRadius.circular(OkRadius.r12),
                  border: Border.all(color: OkColors.divider),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.check_circle,
                            color: OkColors.success, size: 18),
                        const SizedBox(width: OkSpacing.s4),
                        Flexible(
                          child: Text(
                            result?.empty == true
                                ? '没有可总结的消息'.tr
                                : '总结完成'.tr,
                            style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: OkColors.textPrimary),
                          ),
                        ),
                        const Spacer(),
                        if (controller.summaryBadge.value.isNotEmpty)
                          Text(controller.summaryBadge.value,
                              style: const TextStyle(
                                  fontSize: 11,
                                  height: 1,
                                  color: OkColors.textTertiary)),
                        if (controller.modelName.value != null)
                          Container(
                            margin: const EdgeInsets.only(left: OkSpacing.s8),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: OkColors.bgPress,
                              borderRadius:
                                  BorderRadius.circular(OkRadius.pill),
                            ),
                            child: Text(
                              controller.modelName.value!,
                              style: const TextStyle(
                                  fontSize: 11,
                                  height: 1,
                                  color: OkColors.textSecondary),
                            ),
                          ),
                      ],
                    ),
                    if (result != null && !result.empty) ...[
                      const SizedBox(height: OkSpacing.s8),
                      Text(
                        '依据 @count 条消息'
                                .trParams({'count': '${result.textCount}'}) +
                            (result.nonTextCount > 0
                                ? '（另有 @count 条非文本消息未分析）'.trParams(
                                    {'count': '${result.nonTextCount}'})
                                : ''),
                        style: const TextStyle(
                            fontSize: 12, color: OkColors.textSecondary),
                      ),
                    ],
                    const Divider(height: 20, color: OkColors.divider),
                    // E-UX：总结正文按轻量 markdown 渲染（标题/列表/粗体），
                    // 不再直出源码符号
                    OkMarkdownText(summary,
                        baseStyle: const TextStyle(
                            fontSize: 15,
                            height: 1.7,
                            color: OkColors.textPrimary)),
                  ],
                ),
              ),
              const SizedBox(height: OkSpacing.s24),
              Center(
                child: SizedBox(
                  height: 38,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: OkColors.primaryInk,
                      side: const BorderSide(color: OkColors.dividerStrong),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(OkRadius.r8),
                      ),
                      textStyle: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w500),
                    ),
                    onPressed: controller.startSummary,
                    icon: const Icon(Icons.refresh, size: 17),
                    label: Text('重新总结'.tr),
                  ),
                ),
              ),
            ],
          );
        }),
      ),
    );
  }

  Widget _buildFailed() {
    return Obx(() => OkEmptyState(
          icon: Icons.error_outline,
          isError: true,
          title: '任务失败'.tr,
          subtitle: controller.errorMessage.value ?? '请稍后重试'.tr,
          actionText: '重试'.tr,
          onAction: controller.startSummary,
        ));
  }

  Widget _buildCancelled() {
    return OkEmptyState(
      icon: Icons.cancel_outlined,
      title: '任务已取消'.tr,
      actionText: '重新总结'.tr,
      onAction: controller.startSummary,
    );
  }
}
