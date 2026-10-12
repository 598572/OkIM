import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:video_player/video_player.dart';
import 'package:xzll_im_sdk/xzll_im_sdk.dart';

/// 视频全屏播放页面
/// 支持播放/暂停、进度条、横竖屏切换
/// 支持本地缓存：播放成功后自动缓存，离线可播放
class VideoPlayerScreen extends StatefulWidget {
  final String videoUrl;
  final String? msgId;
  final String? chatId;

  const VideoPlayerScreen({
    super.key,
    required this.videoUrl,
    this.msgId,
    this.chatId,
  });

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  VideoPlayerController? _controller;
  bool _showControls = true;
  bool _isInitialized = false;
  String? _errorMessage;
  bool _isLocalFile = false;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
      DeviceOrientation.portraitUp,
    ]);

    _initPlayer();
  }

  Future<void> _initPlayer() async {
    // 优先尝试本地缓存
    final localPath = XZLLIMClient().getLocalVideoPath(widget.videoUrl);
    if (localPath != null && File(localPath).existsSync()) {
      _isLocalFile = true;
      _controller = VideoPlayerController.file(File(localPath));
    } else {
      _controller = VideoPlayerController.networkUrl(Uri.parse(widget.videoUrl));
    }

    _controller!.initialize().then((_) {
      if (mounted) {
        setState(() => _isInitialized = true);
        _controller!.play();
        // 播放成功后缓存视频（仅网络视频且未缓存过）
        if (!_isLocalFile && widget.msgId != null && widget.chatId != null) {
          _cacheVideoAfterPlay();
        }
      }
    }).catchError((error) {
      if (!mounted) return;
      // 网络播放失败，尝试本地缓存
      if (!_isLocalFile) {
        _tryLocalFallback();
      } else {
        setState(() => _errorMessage = '视频加载失败'.tr);
      }
    });

    _controller!.addListener(_onVideoUpdate);
  }

  Future<void> _tryLocalFallback() async {
    final localPath = XZLLIMClient().getLocalVideoPath(widget.videoUrl);
    if (localPath != null && File(localPath).existsSync()) {
      _controller!.removeListener(_onVideoUpdate);
      await _controller!.dispose();

      _controller = VideoPlayerController.file(File(localPath))
        ..initialize().then((_) {
          if (mounted) {
            setState(() {
              _isInitialized = true;
              _isLocalFile = true;
              _errorMessage = null;
            });
            _controller!.play();
          }
        }).catchError((error) {
          if (mounted) {
            setState(() => _errorMessage = '视频加载失败'.tr);
          }
        });
      _controller!.addListener(_onVideoUpdate);
    } else {
      setState(() => _errorMessage = '网络不可用，视频无法加载'.tr);
    }
  }

  void _cacheVideoAfterPlay() {
    XZLLIMClient().cacheVideo(widget.videoUrl, widget.msgId!, widget.chatId!);
  }

  void _onVideoUpdate() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller?.removeListener(_onVideoUpdate);
    _controller?.dispose();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    super.dispose();
  }

  void _togglePlayPause() {
    if (_controller == null) return;
    setState(() {
      if (_controller!.value.isPlaying) {
        _controller!.pause();
      } else {
        _controller!.play();
      }
    });
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
  }

  String _formatDuration(Duration duration) {
    final m = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onTap: _toggleControls,
            child: Center(child: _buildVideoArea()),
          ),
          // CH7W-061：返回键常驻——旧实现把 topbar 也挂在 _showControls 上，
          // 切走控制栏后返回按钮跟着消失只能靠系统手势退出；微信基准下
          // 单击隐藏的只是底部播放控制。
          _buildTopBar(),
          if (_showControls) _buildBottomControls(),
        ],
      ),
    );
  }

  Widget _buildVideoArea() {
    if (_errorMessage != null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, color: Colors.white54, size: 48),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(
              _errorMessage!,
              style: const TextStyle(color: Colors.white54, fontSize: 14),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      );
    }

    if (!_isInitialized || _controller == null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(color: Colors.white),
          const SizedBox(height: 16),
          Text('加载中...'.tr, style: TextStyle(color: Colors.white54, fontSize: 14)),
        ],
      );
    }

    return AspectRatio(
      aspectRatio: _controller!.value.aspectRatio,
      child: VideoPlayer(_controller!),
    );
  }

  Widget _buildTopBar() {
    return Positioned(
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
                icon: const Icon(Icons.arrow_back, color: Colors.white, size: 28),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomControls() {
    if (_controller == null) return const SizedBox.shrink();
    final position = _controller!.value.position;
    final duration = _controller!.value.duration;

    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Colors.black54, Colors.transparent],
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              VideoProgressIndicator(
                _controller!,
                allowScrubbing: true,
                colors: const VideoProgressColors(
                  playedColor: Colors.white,
                  bufferedColor: Colors.white38,
                  backgroundColor: Colors.white12,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  GestureDetector(
                    onTap: _togglePlayPause,
                    child: Icon(
                      _controller!.value.isPlaying ? Icons.pause : Icons.play_arrow,
                      color: Colors.white,
                      size: 28,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '${_formatDuration(position)} / ${_formatDuration(duration)}',
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.screen_rotation, color: Colors.white, size: 22),
                    onPressed: _toggleOrientation,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _toggleOrientation() {
    final isLandscape = MediaQuery.of(context).orientation == Orientation.landscape;
    if (isLandscape) {
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    } else {
      SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeRight]);
    }
  }
}
