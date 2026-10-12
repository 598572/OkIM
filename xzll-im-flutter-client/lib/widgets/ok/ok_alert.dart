import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 居中确认弹窗（照稿 .ok-alert：280 白卡 r16、
/// 标题 17 w600、正文 14 灰居中、双按钮 48px、confirm 主色）。
///
/// `OkAlert.danger(...)` 变体：右侧确认按钮红底白字、按钮区无顶部分隔线。
abstract final class OkAlert {
  /// 通用确认弹窗。返回 true=点了确认；返回 false/null=取消。
  static Future<bool?> show(
    BuildContext context, {
    required String title,
    String? body,
    String? okLabel,
    String? cancelLabel,
    bool danger = false,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => _OkAlertDialog(
        title: title,
        body: body,
        okLabel: okLabel ?? '确定'.tr,
        cancelLabel: cancelLabel ?? '取消'.tr,
        danger: danger,
      ),
    );
  }

  /// 危险操作确认（右侧红底白字按钮，照稿 .ok-alert.danger）
  static Future<bool?> danger(
    BuildContext context, {
    required String title,
    String? body,
    String? okLabel,
    String? cancelLabel,
  }) {
    return show(context,
        title: title, body: body, okLabel: okLabel ?? '删除'.tr,
        cancelLabel: cancelLabel ?? '取消'.tr, danger: true);
  }
}

class _OkAlertDialog extends StatelessWidget {
  const _OkAlertDialog({
    required this.title,
    required this.body,
    required this.okLabel,
    required this.cancelLabel,
    required this.danger,
  });

  final String title;
  final String? body;
  final String okLabel;
  final String cancelLabel;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 48),
      child: Container(
        width: 280,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: OkColors.surface,
          borderRadius: BorderRadius.circular(OkRadius.r16),
          boxShadow: const [
            BoxShadow(color: Color(0x3D000000), blurRadius: 48, offset: Offset(0, 16)),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
              child: Text(title,
                  textAlign: TextAlign.center, style: OkTextStyles.title),
            ),
            if (body != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
                child: Text(
                  body!,
                  textAlign: TextAlign.center,
                  style: OkTextStyles.secondary
                      .copyWith(color: OkColors.textSecondary, height: 1.55),
                ),
              )
            else
              const SizedBox(height: 22),
            // 按钮区（照稿 .a-acts：0.5px 顶分隔；danger 变体无分隔）
            IntrinsicHeight(
              child: Row(
                children: [
                  Expanded(
                    child: _AlertBtn(
                      label: cancelLabel,
                      fg: OkColors.textSecondary,
                      onTap: () => Navigator.of(context).pop(false),
                      showTopBorder: !danger,
                    ),
                  ),
                  Container(width: 0.5, color: OkColors.divider),
                  Expanded(
                    child: _AlertBtn(
                      label: okLabel,
                      fg: OkColors.primary,
                      dangerBg: danger,
                      onTap: () => Navigator.of(context).pop(true),
                      showTopBorder: !danger,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 48px 弹窗按钮（照稿 .a-btn：17px、左分隔 0.5、danger 变体红底白字）
class _AlertBtn extends StatelessWidget {
  const _AlertBtn({
    required this.label,
    required this.fg,
    required this.onTap,
    this.dangerBg = false,
    this.showTopBorder = true,
  });

  final String label;
  final Color fg;
  final VoidCallback onTap;
  final bool dangerBg;
  final bool showTopBorder;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: dangerBg ? OkColors.danger : OkColors.surface,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 48,
          decoration: showTopBorder && !dangerBg
              ? const BoxDecoration(
                  border: Border(
                      top: BorderSide(color: OkColors.divider, width: 0.5)))
              : null,
          alignment: Alignment.center,
          child: Text(
            label,
            style: OkTextStyles.body.copyWith(
              fontSize: 17,
              color: dangerBg ? OkColors.textInverse : fg,
            ),
          ),
        ),
      ),
    );
  }
}
