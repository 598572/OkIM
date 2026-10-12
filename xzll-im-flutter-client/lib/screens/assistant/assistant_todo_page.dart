import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/network/assistant_api.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok_empty_state.dart';

/// 独立待办列表页（E-UX 待办易达，2026-10-07 作者拍板「首页全局入口+独立页」）。
///
/// 待办是个人全局数据（不限会话）；本页直接复用 `/todo/list`，
/// 行样式与助手面板「我的待办」一致（白卡 + 主色勾 + 状态中文化）。
/// 下拉刷新；拉取失败展示可重试错误态，不打断重进。
class AssistantTodoPage extends StatefulWidget {
  const AssistantTodoPage({super.key, this.api});

  /// 供测试注入桩实现
  final AssistantApi? api;

  @override
  State<AssistantTodoPage> createState() => _AssistantTodoPageState();
}

class _AssistantTodoPageState extends State<AssistantTodoPage> {
  AssistantApi get _api => widget.api ?? AssistantApi();

  List<Map<String, dynamic>> _todos = [];
  bool _loading = true;
  bool _failed = false;
  bool _showCancelled = false; // 已忽略默认折叠（M1-c）
  TextEditingController? _editCtrl; // 编辑弹窗共享（退场动画期间仍被引用，随页面销毁释放）

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final todos = await _api.listTodos();
      if (mounted) {
        setState(() => _todos = todos);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _failed = true);
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  /// M1-c：状态变更/编辑；失败 toast 错误信息（服务端中文案），成功后刷新列表
  Future<void> _update(Map<String, dynamic> todo, String action,
      {String? item}) async {
    final todoId = (todo['id'] ?? todo['todoId'] ?? '').toString();
    try {
      await _api.updateTodo(todoId: todoId, action: action, item: item);
      await _load();
    } on AssistantApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(e.message),
            duration: const Duration(seconds: 2)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('操作失败，请重试'.tr),
            duration: const Duration(seconds: 2)));
      }
    }
  }

  Future<void> _showEditDialog(Map<String, dynamic> todo) async {
    _editCtrl?.dispose();
    _editCtrl = TextEditingController(text: (todo['item'] ?? '').toString());
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('编辑待办'.tr),
        content: TextField(
          controller: _editCtrl,
          autofocus: true,
          maxLines: 3,
          maxLength: 500,
          decoration: InputDecoration(hintText: '待办内容'.tr),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('取消'.tr)),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('保存'.tr)),
        ],
      ),
    );
    final text = _editCtrl?.text.trim() ?? '';
    if (saved == true && text.isNotEmpty) {
      await _update(todo, 'EDIT', item: text);
    }
  }

  @override
  void dispose() {
    _editCtrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final open = _todos.where((t) => _statusOf(t) == 'OPEN').toList();
    final done = _todos.where((t) => _statusOf(t) == 'DONE').toList();
    final cancelled =
        _todos.where((t) => _statusOf(t) == 'CANCELLED').toList();
    final title = (!_loading && !_failed && open.isNotEmpty)
        ? '我的待办（@count 条待完成）'
            .trParams({'count': '${open.length}'})
        : '我的待办'.tr;
    return Scaffold(
      appBar: AppBar(title: Text(title), centerTitle: true),
      body: _loading
          ? const Center(
              child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: OkColors.primary)))
          : _failed
              ? OkEmptyState(
                  icon: Icons.error_outline,
                  title: '待办加载失败'.tr,
                  subtitle: '请检查网络后重试'.tr,
                  actionText: '重新加载'.tr,
                  onAction: _load,
                  isError: true,
                )
              : _todos.isEmpty
                  ? OkEmptyState(
                      icon: Icons.checklist,
                      title: '暂无待办'.tr,
                      subtitle: '在聊天页打开「消息助手」，从会话提取待办并确认保存'.tr,
                    )
                  : RefreshIndicator(
                      color: OkColors.primary,
                      onRefresh: _load,
                      child: ListView(
                        padding: const EdgeInsets.all(OkSpacing.s16),
                        children: [
                          if (open.isNotEmpty) ...[
                            _sectionHeader(
                                '待完成（@count）'.trParams({'count': '${open.length}'})),
                            for (final t in open) _todoRow(t),
                          ],
                          if (done.isNotEmpty) ...[
                            _sectionHeader(
                                '已完成（@count）'.trParams({'count': '${done.length}'})),
                            for (final t in done) _todoRow(t),
                          ],
                          if (cancelled.isNotEmpty)
                            _cancelledSection(cancelled),
                        ],
                      ),
                    ),
    );
  }

  String _statusOf(Map<String, dynamic> todo) =>
      ((todo['status'] ?? 'OPEN').toString());

  /// 已忽略折叠区（M1-c）：默认收起，点击展开/收起
  Widget _cancelledSection(List<Map<String, dynamic>> cancelled) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: OkSpacing.s8),
      InkWell(
        borderRadius: BorderRadius.circular(OkRadius.r8),
        onTap: () => setState(() => _showCancelled = !_showCancelled),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: OkSpacing.s8),
          child: Row(children: [
            Text('已忽略（@count）'
                .trParams({'count': '${cancelled.length}'}),
                style: const TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    fontWeight: FontWeight.w600,
                    color: OkColors.textSecondary)),
            const SizedBox(width: OkSpacing.s4),
            Icon(
                _showCancelled
                    ? Icons.expand_less
                    : Icons.expand_more,
                size: 18,
                color: OkColors.textSecondary),
          ]),
        ),
      ),
      if (_showCancelled)
        for (final t in cancelled) _todoRow(t),
    ]);
  }

  Widget _sectionHeader(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: OkSpacing.s8),
      child: Text(text,
          style: const TextStyle(
              fontSize: 13,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: OkColors.textSecondary)),
    );
  }

  /// 待办行：白卡 + 状态图标 + 状态中文化 + ⋮ 操作菜单（M1-c 四能力）。
  /// OPEN：标记完成 / 忽略 / 编辑内容；DONE/CANCELLED：撤销回待办。
  Widget _todoRow(Map<String, dynamic> todo) {
    final status = _statusOf(todo);
    final isOpen = status == 'OPEN';
    final statusLabel = status == 'OPEN'
        ? '待完成'.tr
        : status == 'DONE'
            ? '已完成'.tr
            : '已忽略'.tr;
    final deadlineMs = todo['deadlineMs'];
    final deadlineText = deadlineMs is int
        ? _formatDeadline(DateTime.fromMillisecondsSinceEpoch(deadlineMs))
        : '';
    return Container(
      margin: const EdgeInsets.only(bottom: OkSpacing.s8),
      padding:
          const EdgeInsets.symmetric(horizontal: OkSpacing.s12, vertical: 6),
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
        if (deadlineText.isNotEmpty) ...[
          const SizedBox(width: OkSpacing.s8),
          Text('期限 @deadline'.trParams({'deadline': deadlineText}),
              style: const TextStyle(
                  fontSize: 11, height: 1, color: OkColors.textSecondary)),
        ],
        const SizedBox(width: OkSpacing.s4),
        Text(statusLabel,
            style: const TextStyle(
                fontSize: 11, height: 1, color: OkColors.textTertiary)),
        SizedBox(
          width: 28,
          height: 28,
          child: PopupMenuButton<String>(
            padding: EdgeInsets.zero,
            iconSize: 18,
            icon: const Icon(Icons.more_horiz,
                color: OkColors.textTertiary),
            tooltip: '待办操作'.tr,
            onSelected: (action) {
              if (action == 'EDIT') {
                _showEditDialog(todo);
                return;
              }
              _update(todo, action);
            },
            itemBuilder: (_) => isOpen
                ? [
                    PopupMenuItem(
                        value: 'DONE', height: 40, child: Text('标记完成'.tr)),
                    PopupMenuItem(
                        value: 'CANCELLED', height: 40, child: Text('忽略'.tr)),
                    PopupMenuItem(
                        value: 'EDIT', height: 40, child: Text('编辑内容'.tr)),
                  ]
                : [
                    PopupMenuItem(
                        value: 'REOPEN', height: 40, child: Text('撤销回待办'.tr)),
                  ],
          ),
        ),
      ]),
    );
  }

  String _formatDeadline(DateTime dt) => '@month月@day日 @time'.trParams({
        'month': '${dt.month}',
        'day': '${dt.day}',
        'time':
            '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}'
      });
}

/// 会话列表 AppBar 的全局待办入口：图标 + 未完成数徽标，返回本页后自动刷新。
class AssistantTodoEntryButton extends StatefulWidget {
  const AssistantTodoEntryButton({super.key, this.api});

  /// 供测试注入桩实现
  final AssistantApi? api;

  @override
  State<AssistantTodoEntryButton> createState() =>
      _AssistantTodoEntryButtonState();
}

class _AssistantTodoEntryButtonState extends State<AssistantTodoEntryButton> {
  int _openTodos = 0;
  bool _failed = false;

  AssistantApi get _api => widget.api ?? AssistantApi();

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final todos = await _api.listTodos();
      final open =
          todos.where((t) => ((t['status'] ?? 'OPEN').toString()) == 'OPEN').length;
      if (mounted) {
        setState(() {
          _openTodos = open;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _failed = true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Badge(
        isLabelVisible: !_failed && _openTodos > 0,
        label: Text('$_openTodos'),
        child: const Icon(Icons.checklist),
      ),
      tooltip: '我的待办'.tr,
      onPressed: () async {
        await Get.toNamed(RouterName.assistantTodoList);
        _refresh(); // 独立页保存/变更后返回即刷新徽标
      },
    );
  }
}
