import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 底部操作面板（照稿 .ok-sheet：白底顶部圆角 16、标题 12px 三级灰居中、
/// 52px 行项 icon/彩点/头像 + 16px 文字、danger 红、底部灰底取消行）。
///
/// 变体工厂：
/// - [OkSheet.show]：通用 actions
/// - [OkSheet.showActions]：show 的别名（标题 + 行项）
/// - [OkSheet.showInput]：输入框 + 取消/确定双按钮
/// - [OkSheet.showSwitches]：开关行列表（48x28 胶囊开关，照稿 .ok-switch）
class OkSheetAction {
  const OkSheetAction({
    required this.label,
    this.onTap,
    this.icon,
    this.dotColor,
    this.avatar,
    this.danger = false,
  });

  final String label;
  final VoidCallback? onTap;
  /// 22px 行首图标（默认 tabInactive 灰，danger 时红）
  final IconData? icon;
  /// 彩色状态点（照稿 .s-icdot 12px 圆点）
  final Color? dotColor;
  /// 行首头像（照稿 .s-av 26px 圆头像）
  final Widget? avatar;
  final bool danger;
}

/// 开关行（照稿 showSheet 的开关变体）
class OkSheetSwitchRow {
  const OkSheetSwitchRow({
    required this.label,
    required this.value,
    this.onChanged,
    this.icon,
  });

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final IconData? icon;
}

abstract final class OkSheet {
  static const Radius _topRadius = Radius.circular(OkRadius.r16);

  /// 通用底部面板：标题 + 行项 + 取消。返回选中的 action index（点取消返回 null）。
  static Future<int?> show(
    BuildContext context, {
    String? title,
    required List<OkSheetAction> actions,
    String? cancelLabel,
  }) {
    return showModalBottomSheet<int>(
      context: context,
      backgroundColor: OkColors.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: _topRadius)),
      builder: (ctx) {
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (title != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(0, 13, 0, 5),
                    child: Text(title,
                        style: OkTextStyles.micro.copyWith(
                          fontSize: 12, color: OkColors.textTertiary)),
                  ),
                ...List.generate(actions.length, (i) {
                  final a = actions[i];
                  return _SheetItem(
                    action: a,
                    onTap: () {
                      // 先关面板再执行动作：onTap 内常 Get.toNamed/showDialog
                      // 同步推新路由——先执行再 pop 会弹掉刚推入的新页面
                      // （push-pop 同帧抵消 = 「点击没反应」，复核 P0 纠正）
                      final cb = a.onTap;
                      Navigator.of(ctx).pop(i);
                      cb?.call();
                    },
                  );
                }),
                _SheetCancel(label: cancelLabel ?? '取消'.tr),
              ],
            ),
          ),
        );
      },
    );
  }

  /// showActions = show 的语义别名（部分调用点更喜欢显式命名）
  static Future<int?> showActions(
    BuildContext context, {
    String? title,
    required List<OkSheetAction> actions,
    String? cancelLabel,
  }) =>
      show(context, title: title, actions: actions, cancelLabel: cancelLabel);

  /// 输入型面板（照稿 showInputSheet：标题 + 40px 输入框 + 取消/确定）。
  /// 空白输入返回空串；点取消返回 null。
  static Future<String?> showInput(
    BuildContext context, {
    required String title,
    String? hint,
    String initialValue = '',
    String? okLabel,
    String? cancelLabel,
  }) {
    final controller = TextEditingController(text: initialValue);
    return showModalBottomSheet<String>(
      context: context,
      backgroundColor: OkColors.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: _topRadius)),
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 13, 0, 5),
                  child: Text(title,
                      style: OkTextStyles.micro.copyWith(
                        fontSize: 12, color: OkColors.textTertiary)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                  child: TextField(
                    controller: controller,
                    autofocus: true,
                    style: OkTextStyles.secondary
                        .copyWith(color: OkColors.textPrimary, fontSize: 15),
                    decoration: InputDecoration(
                      hintText: hint,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: OkSpacing.s12, vertical: 10),
                      filled: true,
                      fillColor: OkColors.bgPage,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(OkRadius.r8),
                        borderSide: const BorderSide(color: OkColors.dividerStrong, width: 0.5),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(OkRadius.r8),
                        borderSide: const BorderSide(color: OkColors.dividerStrong, width: 0.5),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(OkRadius.r8),
                        borderSide: const BorderSide(color: OkColors.primary, width: 1),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: _SheetTextButton(
                          label: cancelLabel ?? '取消'.tr,
                          primary: false,
                          onTap: () => Navigator.of(ctx).pop(),
                        ),
                      ),
                      const SizedBox(width: OkSpacing.s12),
                      Expanded(
                        child: _SheetTextButton(
                          label: okLabel ?? '确定'.tr,
                          primary: true,
                          onTap: () => Navigator.of(ctx).pop(controller.text.trim()),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 开关行面板（照稿 .ok-switch 48x28 胶囊）：本地即时切换，返回时各行已回写。
  static Future<void> showSwitches(
    BuildContext context, {
    required String title,
    required List<OkSheetSwitchRow> rows,
    String? cancelLabel,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: OkColors.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: _topRadius)),
      builder: (ctx) {
        return SafeArea(
          top: false,
          child: StatefulBuilder(
            builder: (ctx, setState) {
            // StatefulBuilder 内部维护值副本，开关即时生效
            final values = List<bool>.generate(rows.length, (i) => rows[i].value);
            void toggle(int i) {
              setState(() => values[i] = !values[i]);
              rows[i].onChanged?.call(values[i]);
            }

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 13, 0, 5),
                  child: Text(title,
                      style: OkTextStyles.micro.copyWith(
                          fontSize: 12, color: OkColors.textTertiary)),
                ),
                ...List.generate(rows.length, (i) => _SwitchItem(
                      label: rows[i].label,
                      icon: rows[i].icon,
                      value: values[i],
                      onToggle: () => toggle(i),
                    )),
                _SheetCancel(label: cancelLabel ?? '完成'.tr),
              ],
            );
          },
          ),
        );
      },
    );
  }
}

/// 52px 行项（照稿 .s-item：gap12、padding 0 20、16px 文字、0.5px 顶部分隔）
class _SheetItem extends StatelessWidget {
  const _SheetItem({required this.action, required this.onTap});

  final OkSheetAction action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final a = action;
    final fg = a.danger ? OkColors.danger : OkColors.textPrimary;
    final iconFg = a.danger ? OkColors.danger : OkColors.tabInactive;
    return Material(
      color: OkColors.surface,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: const BoxDecoration(
              border: Border(
                  top: BorderSide(color: OkColors.divider, width: 0.5))),
          child: Row(
            children: [
              if (a.avatar != null)
                SizedBox(width: 26, height: 26, child: a.avatar!)
              else if (a.dotColor != null)
                Container(
                  width: 12, height: 12,
                  margin: const EdgeInsets.symmetric(horizontal: 5),
                  decoration:
                      BoxDecoration(color: a.dotColor, shape: BoxShape.circle),
                )
              else if (a.icon != null)
                SizedBox(
                  width: 22, height: 22,
                  child: Icon(a.icon, size: 22, color: iconFg),
                ),
              const SizedBox(width: OkSpacing.s12),
              Text(a.label, style: OkTextStyles.body.copyWith(color: fg)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 底部灰底取消行（照稿 .s-cancel：50px 高、bgPage 底、上间距 8）
class _SheetCancel extends StatelessWidget {
  const _SheetCancel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: OkColors.bgPage,
      child: InkWell(
        onTap: () => Navigator.of(context).pop(),
        child: Container(
          height: 50,
          margin: const EdgeInsets.only(top: OkSpacing.s8),
          alignment: Alignment.center,
          child: Text(label,
              style: OkTextStyles.body.copyWith(color: OkColors.textSecondary)),
        ),
      ),
    );
  }
}

/// sheet 内 40px 文本按钮（照稿 .s-acts .ok-btn.m：secondary / primary）
class _SheetTextButton extends StatelessWidget {
  const _SheetTextButton({required this.label, required this.primary, required this.onTap});

  final String label;
  final bool primary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = primary ? OkColors.primary : OkColors.bgNav;
    final fg = primary ? OkColors.textInverse : OkColors.textPrimary;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(OkRadius.r8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(OkRadius.r8),
        child: Container(
          height: 40,
          alignment: Alignment.center,
          child: Text(label,
              style: OkTextStyles.secondary.copyWith(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: fg,
              )),
        ),
      ),
    );
  }
}

/// 开关行（照稿 .cell 样式行 + .ok-switch 48x28 胶囊开关）
class _SwitchItem extends StatelessWidget {
  const _SwitchItem({
    required this.label,
    required this.value,
    required this.onToggle,
    this.icon,
  });

  final String label;
  final bool value;
  final VoidCallback onToggle;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onToggle,
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: const BoxDecoration(
            border: Border(
                top: BorderSide(color: OkColors.divider, width: 0.5))),
        child: Row(
          children: [
            if (icon != null) ...[
              SizedBox(
                width: 22, height: 22,
                child: Icon(icon, size: 22, color: OkColors.tabInactive)),
              const SizedBox(width: OkSpacing.s12),
            ],
            Expanded(
              child: Text(label, style: OkTextStyles.body),
            ),
            GestureDetector(onTap: onToggle, child: _OkSwitch(value: value)),
          ],
        ),
      ),
    );
  }
}

/// 胶囊开关（照稿 .ok-switch：48x28、999 圆角、24px 白圆点、.2s 曲线）
class _OkSwitch extends StatelessWidget {
  const _OkSwitch({required this.value});

  final bool value;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: const Cubic(0.32, 0.72, 0, 1),
      width: 48,
      height: 28,
      padding: const EdgeInsets.all(1),
      decoration: BoxDecoration(
        color: value ? OkColors.primary : OkColors.bgChat,
        borderRadius: BorderRadius.circular(OkRadius.pill),
        border: Border.all(
            color: value ? OkColors.primary : OkColors.dividerStrong,
            width: 0.5),
      ),
      child: AnimatedAlign(
        duration: const Duration(milliseconds: 220),
        curve: const Cubic(0.32, 0.72, 0, 1),
        alignment: value ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: 24,
          height: 24,
          decoration: const BoxDecoration(
            color: OkColors.surface,
            shape: BoxShape.circle,
            boxShadow: [BoxShadow(color: Color(0x40000000), blurRadius: 3, offset: Offset(0, 1))],
          ),
        ),
      ),
    );
  }
}
