import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:xzll_im_flutter_client/screens/friend/scan/scan_controller.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 扫一扫页（照稿 s-scan：沉浸式黑底 + 四角绿色取景框（四周暗化）+
/// 绿色扫描线 2.1s 上下往返 + 提示文字；识别成功底部弹出白卡结果）。
///
/// [controller]/[scanner] 可注入（widget test 在无相机环境注入占位 widget）。
class ScanView extends StatelessWidget {
  const ScanView({super.key, this.controller, this.scanner});

  final ScanController? controller;
  final Widget? scanner;

  @override
  Widget build(BuildContext context) {
    final ctl = controller ?? Get.put(ScanController());
    return Scaffold(
      backgroundColor: const Color(0xFF12161D),
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: Text('扫一扫'.tr,
            style: OkTextStyles.title.copyWith(color: OkColors.textInverse)),
        centerTitle: true,
        backgroundColor: Colors.transparent,
        foregroundColor: OkColors.textInverse,
        elevation: 0,
      ),
      body: Stack(
        children: [
          // 相机取景（或注入的占位）
          Positioned.fill(
            child: scanner ??
                MobileScanner(
                  controller: MobileScannerController(
                    detectionSpeed: DetectionSpeed.noDuplicates,
                  ),
                  errorBuilder: (context, error) => _ErrorFallback(error: error),
                  onDetect: (capture) {
                    final barcode = capture.barcodes.firstOrNull;
                    final value = barcode?.rawValue;
                    if (value != null && value.isNotEmpty) {
                      ctl?.handleContent(value);
                    }
                  },
                ),
          ),
          // 取景舞台（照稿 .scan-stage：取景框 + 扫描线 + 提示 + 结果卡）
          _ScanStage(controller: ctl),
        ],
      ),
    );
  }
}

/// 取景舞台：四周暗化 + 232 取景框（四角 3px 绿角标）+ 扫描线 + 提示 + 结果卡
class _ScanStage extends StatefulWidget {
  const _ScanStage({required this.controller});

  final ScanController? controller;

  @override
  State<_ScanStage> createState() => _ScanStageState();
}

class _ScanStageState extends State<_ScanStage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _line = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2100),
  );

  @override
  void initState() {
    super.initState();
    // 照稿 scanmove 2.1s cubic-bezier(.45,0,.55,1) 无限往返
    _line.repeat(reverse: true);
  }

  @override
  void dispose() {
    _line.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      // 走查 4/5/6 轮：232 取景框偏小，放大到屏宽 64%（约 268，沉浸式微信观感）
      const frameSize = 268.0;
      // 取景框水平垂直居中于内容区（此前 -60 上移导致偏上不居中）
      final top = (constraints.maxHeight - frameSize) / 2;
      return Stack(
        children: [
          Positioned(
            left: (constraints.maxWidth - frameSize) / 2,
            top: top < 0 ? 0 : top,
            child: _Viewfinder(
              size: frameSize,
              lineValue: Curves.easeInOut.transform(_line.value),
            ),
          ),
          // 提示文字（照稿 .scan-tip：#BABEC4）
          Positioned(
            left: 0,
            right: 0,
            top: (top < 0 ? 0 : top) + frameSize + 34,
            child: Obx(() {
              final hasResult = widget.controller?.result.value != null;
              if (hasResult) return const SizedBox.shrink();
              return Text(
                '将二维码放入取景框内，即可自动扫描'.tr,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 13, color: Color(0xFFBABEC4)),
              );
            }),
          ),
          // 识别结果卡（照稿 .scan-result：白卡紧贴取景框下方排布，
          // 不再沉到屏幕底部贴边——按钮组随卡内容就近展示）
          Positioned(
            left: OkSpacing.s16,
            right: OkSpacing.s16,
            top: (top < 0 ? 0 : top) + frameSize + OkSpacing.s16,
            child: Obx(() {
              final user = widget.controller?.result.value;
              if (user == null) return const SizedBox.shrink();
              final sent = widget.controller?.requestSent.value ?? false;
              final isFriend =
                  widget.controller?.alreadyFriend.value ?? false;
              return _ScanResultCard(
                controller: widget.controller,
                name: user.displayName,
                sub: 'OkIM 号：@id · @source'.trParams({
                  'id': user.userName ?? user.userId,
                  'source': '来源 二维名片'.tr,
                }),
                sent: sent,
                isFriend: isFriend,
              );
            }),
          ),
        ],
      );
    });
  }
}

/// 取景框：四周暗化（照稿 box-shadow 0 0 0 5000px 55% 黑）+ 四角 3px 绿角标 + 扫描线
class _Viewfinder extends StatelessWidget {
  const _Viewfinder({required this.size, required this.lineValue});

  final double size;
  /// 扫描线进度 0→1→0（easeInOut 已映射）
  final double lineValue;

  @override
  Widget build(BuildContext context) {
    const travel = 200.0; // 照稿 keyframes translateY(0 → 200px)
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        // 四周暗化（CSS 0 0 0 5000px color-mix 55% 的 Flutter 等价：大 spreadRadius 实心投影）
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF12161D).withValues(alpha: 0.55),
            blurRadius: 0,
            spreadRadius: 1000,
          ),
        ],
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 四角角标（照稿 .scan-frame i：26x26、3px、r14 外角）
          _corner(Alignment.topLeft,
              const BorderRadius.only(topLeft: Radius.circular(14))),
          _corner(Alignment.topRight,
              const BorderRadius.only(topRight: Radius.circular(14))),
          _corner(Alignment.bottomLeft,
              const BorderRadius.only(bottomLeft: Radius.circular(14))),
          _corner(Alignment.bottomRight,
              const BorderRadius.only(bottomRight: Radius.circular(14))),
          // 扫描线（照稿 .scan-line：2.5 高、左右 12 内缩、绿渐变）
          Positioned(
            left: 12,
            right: 12,
            top: 14 + travel * lineValue,
            child: Container(
              height: 2.5,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(2),
                gradient: const LinearGradient(
                  colors: [Colors.transparent, OkColors.primary, Colors.transparent],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _corner(Alignment alignment, BorderRadius radius) {
    return Align(
      alignment: alignment,
      child: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          border: Border.all(color: OkColors.primary, width: 3),
          borderRadius: radius,
          color: Colors.transparent,
        ),
      ),
    );
  }
}

/// 结果卡（照稿 .scan-result：r16 白卡 + 类型标签/名字/来源 + 双按钮）
class _ScanResultCard extends StatelessWidget {
  const _ScanResultCard({
    required this.controller,
    required this.name,
    required this.sub,
    required this.sent,
    this.isFriend = false,
  });

  final ScanController? controller;
  final String name;
  final String sub;
  final bool sent;
  /// 已是好友：主按钮转「发消息」直达聊天，不再显示「添加好友」
  final bool isFriend;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(OkSpacing.s16),
      decoration: BoxDecoration(
        color: OkColors.surface,
        borderRadius: BorderRadius.circular(OkRadius.r16),
        boxShadow: const [
          BoxShadow(color: Color(0x4D000000), blurRadius: 40, offset: Offset(0, 16)),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('二维码 · 好友名片'.tr,
              style: OkTextStyles.micro.copyWith(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                  color: OkColors.primaryInk)),
          const SizedBox(height: OkSpacing.s4),
          Text(name, style: OkTextStyles.title.copyWith(fontSize: 17)),
          const SizedBox(height: 2),
          Text(sub, style: OkTextStyles.caption),
          const SizedBox(height: OkSpacing.s12 + 2),
          Row(
            children: [
              Expanded(
                child: controller == null
                    ? const SizedBox.shrink()
                    : _CardButton(
                        label: sent
                            ? '已发送'.tr
                            : (isFriend ? '发消息'.tr : '添加到通讯录'.tr),
                        primary: !sent,
                        disabled: sent,
                        onTap: sent
                            ? null
                            : (isFriend
                                ? controller!.startChat
                                : controller!.sendFriendRequest),
                      ),
              ),
              const SizedBox(width: OkSpacing.s12 - 2),
              Expanded(
                child: controller == null
                    ? const SizedBox.shrink()
                    : _CardButton(
                        label: '重新扫描'.tr,
                        primary: false,
                        onTap: controller!.rescan,
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 结果卡按钮（照稿 .ok-btn.m：36 高；primary 主色 / outline 描边 / 灰 disabled）
class _CardButton extends StatelessWidget {
  const _CardButton({
    required this.label,
    required this.primary,
    this.onTap,
    this.disabled = false,
  });

  final String label;
  final bool primary;
  final VoidCallback? onTap;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    if (disabled) {
      return Container(
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: OkColors.bgChat,
          borderRadius: BorderRadius.circular(OkRadius.r8),
        ),
        child: Text(label,
            style: OkTextStyles.secondary.copyWith(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: OkColors.textSecondary)),
      );
    }
    if (primary) {
      return Material(
        color: OkColors.primary,
        borderRadius: BorderRadius.circular(OkRadius.r8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(OkRadius.r8),
          child: Container(
            height: 36,
            alignment: Alignment.center,
            child: Text(label,
                style: OkTextStyles.secondary.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: OkColors.textInverse)),
          ),
        ),
      );
    }
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(OkRadius.r8),
      child: Container(
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(OkRadius.r8),
          border: Border.all(color: OkColors.dividerStrong, width: 1),
        ),
        child: Text(label,
            style: OkTextStyles.secondary.copyWith(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: OkColors.textPrimary)),
      ),
    );
  }
}

/// 相机不可用（未授权/被占用/模拟器无摄像头）：黑底提示，不崩溃
class _ErrorFallback extends StatelessWidget {
  const _ErrorFallback({required this.error});

  final MobileScannerException error;

  @override
  Widget build(BuildContext context) {
    final denied = error.errorCode == MobileScannerErrorCode.permissionDenied;
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.no_photography_outlined,
                size: 48, color: OkColors.surface),
            const SizedBox(height: OkSpacing.s12),
            Text(
              denied
                  ? '相机权限未开启，请在系统设置中允许'.tr
                  : '相机不可用，请稍后再试'.tr,
              style: OkTextStyles.caption.copyWith(color: OkColors.surface),
            ),
          ],
        ),
      ),
    );
  }
}
