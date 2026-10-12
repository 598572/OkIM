import 'dart:io';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:xzll_im_flutter_client/services/save_media_service.dart';
import 'package:xzll_im_flutter_client/widgets/media/video_player_screen.dart';
import 'package:get/get.dart';

/// 全屏媒体查看器 - 支持图片和视频
/// 对标微信：点击图片/视频进入全屏，左右滑动切换，双指缩放。
///
/// CH7W-061 手势对齐微信基准：
/// - 双指捏合自由缩放平移（InteractiveViewer 原生能力）
/// - 双击以点击点为锚切换 1:1 ↔ 3 档（从 ImmersiveImageViewer 移植，
///   但档位判定以 _transform 的实际 scale 为唯一真值源——pinch 手动
///   缩放后双击仍能正确互补切换，不存在布尔失同步）
/// - 单击：放大态先还原到 1:1；已 1:1 则关闭查看器
///   （微信语义：单击恢复；作者原话「放大后点击可以恢复」）
/// - 放大中禁用左右翻页：缩放平移与 PageView 横滑手势打架，scale>1
///   时必须让位给 InteractiveViewer，否则横移拖图会被翻页打断
/// - 顶栏常驻：旧实现随单击显隐，「关不掉页面」之外还有隐藏后找不到
///   关闭按钮的次生问题；CH7W-064 登记存图真实现（需相册权限+插件），
///   原先点了就弹「保存成功」的 TODO 空壳假成功按钮一并摘除
class FullscreenMediaViewer extends StatefulWidget {
  final List<String> mediaUrls; // 所有媒体URL列表
  final int initialIndex; // 初始显示的索引
  final bool isVideo; // 是否是视频模式
  /// 本地缓存路径映射：网络URL -> 本地文件路径
  final Map<String, String> localPaths;

  const FullscreenMediaViewer({
    super.key,
    required this.mediaUrls,
    this.initialIndex = 0,
    this.isVideo = false,
    this.localPaths = const {},
  });

  @override
  State<FullscreenMediaViewer> createState() => _FullscreenMediaViewerState();
}

class _FullscreenMediaViewerState extends State<FullscreenMediaViewer> {
  late PageController _pageController;
  late int _currentIndex;
  final TransformationController _transform = TransformationController();
  TapDownDetails? _doubleTapDetails;
  /// 是否处于放大态（由 listener 从 _transform 实际 scale 推导）。
  bool _zoomed = false;

  /// 放大态唯一判定阈值：listener（驱动禁翻页）、双击互补切换、单击还原
  /// 三处共用，杜绝「pinch 停在中间档时翻页已锁死、双击却又叠 3x」的裂口。
  /// 提高门槛的意义：轻微 pinch（<1.05 几乎不可见）不改变交互语义，翻页仍可用。
  static const double _kZoomThreshold = 1.05;
  static const double _kDoubleTapScale = 3.0;

  /// URL → 本地缓存文件是否可用。localPaths 构造后不变，
  /// initState 一次性预解析，避免 itemBuilder 高频重建路径同步 stat 磁盘。
  late final Map<String, bool> _localAvailability;

  bool get _isZoomed =>
      _transform.value.getMaxScaleOnAxis() > _kZoomThreshold;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);
    _localAvailability = widget.localPaths.map(
      (url, path) => MapEntry(url, path.isNotEmpty && File(path).existsSync()),
    );
    _transform.addListener(_onTransformChanged);
  }

  @override
  void dispose() {
    _transform.removeListener(_onTransformChanged);
    _transform.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _onTransformChanged() {
    final zoomed = _isZoomed;
    if (zoomed != _zoomed) {
      setState(() => _zoomed = zoomed);
    }
  }

  void _handleDoubleTap() {
    if (!_isZoomed && _doubleTapDetails != null) {
      // 以双击点为锚放大（translate-scale-translate 合成锚定点击点）
      final pos = _doubleTapDetails!.localPosition;
      _transform.value = Matrix4.identity()
        ..translateByDouble(pos.dx, pos.dy, 0, 1)
        ..scaleByDouble(_kDoubleTapScale, _kDoubleTapScale, 1, 1)
        ..translateByDouble(-pos.dx, -pos.dy, 0, 1);
      return;
    }
    // 已放大或无锚点：复位动画还原
    _transform.value = Matrix4.identity();
  }

  void _handleSingleTap() {
    if (_zoomed) {
      // 放大态单击：先还原到 1:1（作者要求「点击可以恢复」）
      _transform.value = Matrix4.identity();
    } else {
      // 1:1 态单击：关闭查看器（微信语义）
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        key: const ValueKey('ch7w061-gesture-layer'),
        behavior: HitTestBehavior.opaque,
        onTap: _handleSingleTap,
        onDoubleTapDown: (details) => _doubleTapDetails = details,
        onDoubleTap: _handleDoubleTap,
        child: Stack(
          children: [
            // 图片/视频 PageView。放大中换 NeverScrollable 禁翻页，
            // 把横滑手势完整让给 InteractiveViewer 平移。
            PageView.builder(
              controller: _pageController,
              itemCount: widget.mediaUrls.length,
              onPageChanged: (index) {
                // 复核 P2：跨页矩阵残留——pinch 收在缩小档（<阈值，未判放大）
                // 时翻页仍可用，旧页残留的缩小矩阵会被下一页 InteractiveViewer
                // 继承（下一张开局就是半尺寸）；放大态则保持矩阵不介入。
                if (!_zoomed) _transform.value = Matrix4.identity();
                setState(() => _currentIndex = index);
              },
              physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
              itemBuilder: (context, index) {
                if (widget.isVideo) {
                  return _buildVideoPlayer(widget.mediaUrls[index]);
                }
                return _buildImageViewer(widget.mediaUrls[index]);
              },
            ),
            // 顶部控制栏（常驻：关闭/页码始终可见）
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black54, Colors.transparent],
                    ),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white, size: 28),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      const Spacer(),
                      Text(
                        '${_currentIndex + 1}/${widget.mediaUrls.length}',
                        style: const TextStyle(color: Colors.white, fontSize: 16),
                      ),
                      // CH7W-064：保存到相册（图片/视频都支持，微信语义）。
                      // 图片优先本地缓存路径；视频走缓存下载后 Gal.putVideo。
                      IconButton(
                        icon: const Icon(Icons.save_alt,
                            color: Colors.white, size: 24),
                        tooltip: '保存到相册'.tr,
                        onPressed: () {
                          final url = widget.mediaUrls[_currentIndex];
                          widget.isVideo
                              ? SaveMediaService.saveVideo(url)
                              : SaveMediaService.saveImage(
                                  url,
                                  localPath: widget.localPaths[url],
                                );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImageViewer(String url) {
    final localPath = widget.localPaths[url];
    // 可用性已在 initState 预解析进 _localAvailability，此处不再 stat 磁盘
    final hasLocal = _localAvailability[url] ?? false;

    return Center(
      child: InteractiveViewer(
        transformationController: _transform,
        minScale: 0.5,
        maxScale: 4.0,
        child: CachedNetworkImage(
          imageUrl: url,
          fit: BoxFit.contain,
          placeholder: (_, __) {
            // 加载中原地显示本地缩略图（如果有）
            if (hasLocal && localPath != null) {
              return Image.file(File(localPath), fit: BoxFit.contain);
            }
            return const Center(child: CircularProgressIndicator(color: Colors.white));
          },
          errorWidget: (_, __, ___) {
            // 网络加载失败时回退到本地缩略图
            if (hasLocal && localPath != null) {
              return Image.file(File(localPath), fit: BoxFit.contain);
            }
            return const Icon(Icons.broken_image, color: Colors.white54, size: 64);
          },
        ),
      ),
    );
  }

  Widget _buildVideoPlayer(String url) {
    return GestureDetector(
      onTap: () {
        // 跳转到独立的视频播放页面，获得完整控制体验
        Navigator.push(context, MaterialPageRoute(
          builder: (_) => VideoPlayerScreen(videoUrl: url),
        ));
      },
      child: const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.play_circle_outline, color: Colors.white, size: 80),
            SizedBox(height: 16),
            Text('点击播放视频', style: TextStyle(color: Colors.white54, fontSize: 14)),
          ],
        ),
      ),
    );
  }
}
