import 'package:flutter/material.dart';

import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/services/save_media_service.dart';

/// 微信式沉浸式全屏图查看器（CH7W-050 收尾）。
/// 替代旧的 _FullScreenImagePage（白底 + AppBar 普通页面 →「没有全屏放大的感觉」）：
/// 黑背景、无 AppBar、捏合/双击缩放、右上角一键关闭。
class ImmersiveImageViewer extends StatefulWidget {
  final String url;

  const ImmersiveImageViewer({super.key, required this.url});

  @override
  State<ImmersiveImageViewer> createState() => _ImmersiveImageViewerState();
}

class _ImmersiveImageViewerState extends State<ImmersiveImageViewer> {
  /// 对外公开 transformationController，widget test 可直接断言缩放档位
  final TransformationController _transform = TransformationController();

  TapDownDetails? _doubleTapDetails;

  /// 放大态判定以 _transform 的实际 scale 为唯一真值源（CH7W-061 对齐
  /// FullscreenMediaViewer 同款手法）：pinch 手动缩放后单击/双击不会状态错位。
  bool get _isZoomed => _transform.value.getMaxScaleOnAxis() > 1.05;

  void _handleDoubleTap() {
    if (!_isZoomed && _doubleTapDetails != null) {
      // 以双击点为锚放大（微信语义双击=切最大档，translate-scale-translate 锚定点击点）
      const scale = 3.0;
      final pos = _doubleTapDetails!.localPosition;
      _transform.value = Matrix4.identity()
        ..translateByDouble(pos.dx, pos.dy, 0, 1)
        ..scaleByDouble(scale, scale, 1, 1)
        ..translateByDouble(-pos.dx, -pos.dy, 0, 1);
      return;
    }
    // 已放大或无锚点：复位动画还原
    _transform.value = Matrix4.identity();
  }

  void _handleSingleTap() {
    if (_isZoomed) {
      // 放大态单击：先还原到 1:1（作者要求「点击可以恢复」）
      _transform.value = Matrix4.identity();
    } else {
      // 1:1 态单击：关闭查看器（微信语义）
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final resolved = ApiConstants.resolveMediaUrl(widget.url);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          InteractiveViewer(
            transformationController: _transform,
            maxScale: 5,
            child: Center(
              child: Image.network(
                resolved,
                fit: BoxFit.contain,
                loadingBuilder: (_, child, progress) => progress == null
                    ? child
                    : const Center(
                        child: SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                errorBuilder: (_, __, err) {
                  debug('❌ 全屏图加载失败: $err, url=$resolved');
                  return const Icon(
                    Icons.broken_image_outlined,
                    size: 48,
                    color: Colors.grey,
                  );
                },
              ),
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _handleSingleTap,
            onDoubleTapDown: (details) => _doubleTapDetails = details,
            onDoubleTap: _handleDoubleTap,
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.all(8),
                // CH7W-064：存图真实现（假成功按钮曾在 CH7W-061 摘除）
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.save_alt, color: Colors.white),
                      tooltip: '保存到相册'.tr,
                      onPressed: () =>
                          SaveMediaService.saveImage(widget.url),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
