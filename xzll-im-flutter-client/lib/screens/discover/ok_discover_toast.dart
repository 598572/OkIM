import 'package:flutter/material.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 发现页通用 toast（对齐设计稿 .toast：深底白字胶囊、底部浮层、2 秒自动消失）。
///
/// 用 ScaffoldMessenger 实现，不依赖 Get 全局 context，widget test 可断言文案。
void okDiscoverToast(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.of(context);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(color: OkColors.textInverse, fontSize: 14),
        ),
        backgroundColor: OkColors.toastBg,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.symmetric(horizontal: 48, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        duration: const Duration(seconds: 2),
        elevation: 0,
      ),
    );
}
