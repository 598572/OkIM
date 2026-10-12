import 'package:flutter/material.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 消息送达状态（照稿 .deliv：26px 宽列、16px 图标、read 态主色双勾）。
enum OkDelivStatus { sending, sent, read, failed }

/// 送达状态事件
enum OkDelivEvent { sent, read, fail, retry }

/// 送达状态机流转（纯函数，单测覆盖）：
/// - sending + sent → sent；sending + fail → failed
/// - sent + read → read
/// - failed + retry → sending
/// - 幂等/非法流转保持原状态（read 是终态，failed + sent 不复活）
OkDelivStatus nextDelivState(OkDelivStatus current, OkDelivEvent event) {
  switch (current) {
    case OkDelivStatus.sending:
      switch (event) {
        case OkDelivEvent.sent:
          return OkDelivStatus.sent;
        case OkDelivEvent.fail:
          return OkDelivStatus.failed;
        default:
          return current;
      }
    case OkDelivStatus.sent:
      return event == OkDelivEvent.read ? OkDelivStatus.read : current;
    case OkDelivStatus.failed:
      return event == OkDelivEvent.retry ? OkDelivStatus.sending : current;
    case OkDelivStatus.read:
      return current; // 终态
  }
}

/// 送达状态视觉组件（26px 宽、右下对齐贴气泡）：
/// - sending：13px 小 spinner（照稿 .mini-spin）
/// - sent：灰单勾（textTertiary）
/// - read：绿双勾（主色，后勾略小）
/// - failed：红时钟图标，可点（onTapFailed 触发重发/提示）
class OkDelivState extends StatelessWidget {
  const OkDelivState({super.key, required this.status, this.onTapFailed});

  final OkDelivStatus status;
  final VoidCallback? onTapFailed;

  @override
  Widget build(BuildContext context) {
    Widget child;
    switch (status) {
      case OkDelivStatus.sending:
        child = const SizedBox(
          width: 13,
          height: 13,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            valueColor: AlwaysStoppedAnimation<Color>(OkColors.textTertiary),
          ),
        );
      case OkDelivStatus.sent:
        child = const Icon(Icons.check, size: 16, color: OkColors.textTertiary);
      case OkDelivStatus.read:
        child = const _DoubleCheck();
      case OkDelivStatus.failed:
        child = GestureDetector(
          onTap: onTapFailed,
          child: const Icon(Icons.schedule, size: 16, color: OkColors.danger),
        );
    }
    return SizedBox(
      width: 26,
      child: Padding(
        padding: const EdgeInsets.only(bottom: OkSpacing.s8),
        child: child,
      ),
    );
  }
}

/// 双勾（照稿 read 态：16px + 15px 双勾，主色）
class _DoubleCheck extends StatelessWidget {
  const _DoubleCheck();

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: const [
          Icon(Icons.check, size: 16, color: OkColors.primary),
          SizedBox(width: 1),
          Icon(Icons.check, size: 15, color: OkColors.primary),
        ],
      ),
    );
  }
}
