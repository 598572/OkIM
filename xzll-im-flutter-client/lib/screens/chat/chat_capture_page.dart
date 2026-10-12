import 'dart:async';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:video_player/video_player.dart';

enum ChatCaptureType { image, video }

class ChatCaptureResult {
  const ChatCaptureResult({
    required this.path,
    required this.type,
    this.duration = 0,
  });

  final String path;
  final ChatCaptureType type;
  final int duration;
}

class ChatCapturePage extends StatefulWidget {
  const ChatCapturePage({super.key});

  @override
  State<ChatCapturePage> createState() => _ChatCapturePageState();
}

class _ChatCapturePageState extends State<ChatCapturePage> {
  CameraController? _cameraController;
  VideoPlayerController? _videoController;
  List<CameraDescription> _cameras = [];
  ChatCaptureResult? _result;
  bool _isInitializing = true;
  bool _isRecording = false;
  bool _isTakingPhoto = false;
  bool _isSwitchingCamera = false;
  String? _error;
  DateTime? _recordingStartedAt;
  Timer? _recordingTimer;
  int _recordingSeconds = 0;
  int _cameraIndex = 0;

  @override
  void initState() {
    super.initState();
    _initCamera();
  }

  @override
  void dispose() {
    _recordingTimer?.cancel();
    _cameraController?.dispose();
    _videoController?.dispose();
    super.dispose();
  }

  Future<void> _initCamera() async {
    setState(() {
      _isInitializing = true;
      _error = null;
    });

    final cameraStatus = await Permission.camera.request();
    final micStatus = await Permission.microphone.request();
    if (!cameraStatus.isGranted || !micStatus.isGranted) {
      setState(() {
        _isInitializing = false;
        _error = '需要相机和麦克风权限才能拍摄'.tr;
      });
      return;
    }

    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        setState(() {
          _isInitializing = false;
          _error = '未找到可用摄像头'.tr;
        });
        return;
      }

      await _setupController(_cameras[_cameraIndex]);
    } catch (e, s) {
      if (!mounted) return;
      setState(() {
        _isInitializing = false;
        _error = '相机初始化失败: @e'.trParams({'e': '$e'});
      });
    }
  }

  Future<void> _setupController(CameraDescription camera) async {
    final oldController = _cameraController;
    final controller = CameraController(
      camera,
      ResolutionPreset.high,
      enableAudio: true,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );

    _cameraController = controller;
    await oldController?.dispose();
    await controller.initialize();
    await controller.setFlashMode(FlashMode.off);

    if (!mounted) return;
    setState(() {
      _isInitializing = false;
      _isSwitchingCamera = false;
    });
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2 || _isRecording || _isSwitchingCamera) return;
    setState(() => _isSwitchingCamera = true);
    _cameraIndex = (_cameraIndex + 1) % _cameras.length;
    try {
      await _setupController(_cameras[_cameraIndex]);
    } catch (e, s) {
      if (!mounted) return;
      setState(() {
        _isSwitchingCamera = false;
        _error = '切换摄像头失败: @e'.trParams({'e': '$e'});
      });
    }
  }

  Future<void> _takePhoto() async {
    final controller = _cameraController;
    if (controller == null ||
        !controller.value.isInitialized ||
        _isRecording ||
        _isTakingPhoto ||
        _result != null) {
      return;
    }

    setState(() => _isTakingPhoto = true);
    try {
      final file = await controller.takePicture();
      if (!mounted) return;
      setState(() {
        _result = ChatCaptureResult(
          path: file.path,
          type: ChatCaptureType.image,
        );
        _isTakingPhoto = false;
      });
    } catch (e, s) {
      if (!mounted) return;
      setState(() {
        _isTakingPhoto = false;
        _error = '拍照失败: @e'.trParams({'e': '$e'});
      });
    }
  }

  Future<void> _startVideoRecording() async {
    final controller = _cameraController;
    if (controller == null ||
        !controller.value.isInitialized ||
        _isRecording ||
        _isTakingPhoto ||
        _result != null) {
      return;
    }

    try {
      await controller.startVideoRecording();
      _recordingStartedAt = DateTime.now();
      _recordingTimer?.cancel();
      _recordingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || _recordingStartedAt == null) return;
        setState(() {
          _recordingSeconds = DateTime.now()
              .difference(_recordingStartedAt!)
              .inSeconds;
        });
      });
      if (!mounted) return;
      setState(() {
        _isRecording = true;
        _recordingSeconds = 0;
      });
    } catch (e, s) {
      if (!mounted) return;
      setState(() => _error = '开始录像失败: @e'.trParams({'e': '$e'}));
    }
  }

  Future<void> _stopVideoRecording() async {
    final controller = _cameraController;
    if (controller == null || !_isRecording) return;

    try {
      final file = await controller.stopVideoRecording();
      final duration = _recordingStartedAt == null
          ? _recordingSeconds
          : DateTime.now().difference(_recordingStartedAt!).inSeconds;
      _recordingTimer?.cancel();
      _recordingStartedAt = null;

      final result = ChatCaptureResult(
        path: file.path,
        type: ChatCaptureType.video,
        duration: duration,
      );
      await _prepareVideoPreview(result);
      if (!mounted) return;
      setState(() {
        _result = result;
        _isRecording = false;
        _recordingSeconds = 0;
      });
    } catch (e, s) {
      if (!mounted) return;
      setState(() {
        _isRecording = false;
        _error = '结束录像失败: @e'.trParams({'e': '$e'});
      });
    }
  }

  Future<void> _prepareVideoPreview(ChatCaptureResult result) async {
    await _videoController?.dispose();
    final controller = VideoPlayerController.file(File(result.path));
    _videoController = controller;
    await controller.initialize();
    await controller.setLooping(true);
    await controller.play();
  }

  Future<void> _retake() async {
    final oldResult = _result;
    await _videoController?.dispose();
    _videoController = null;
    if (!mounted) return;
    setState(() => _result = null);

    if (oldResult != null) {
      unawaited(_deleteFileIfExists(oldResult.path));
    }
  }

  Future<void> _deleteFileIfExists(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // 临时拍摄文件删除失败不影响用户重新拍摄。
      debug('删除临时拍摄文件失败');
    }
  }

  void _send() {
    final result = _result;
    if (result == null) return;
    Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(child: _buildBody()),
            _buildTopBar(),
            Align(
              alignment: Alignment.bottomCenter,
              child: _result == null
                  ? _buildCaptureControls()
                  : _buildPreviewControls(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_isInitializing) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _error!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 16),
          ),
        ),
      );
    }

    final result = _result;
    if (result != null) {
      if (result.type == ChatCaptureType.image) {
        return Image.file(
          File(result.path),
          width: double.infinity,
          height: double.infinity,
          fit: BoxFit.contain,
        );
      }

      final videoController = _videoController;
      if (videoController == null || !videoController.value.isInitialized) {
        return const Center(
          child: CircularProgressIndicator(color: Colors.white),
        );
      }
      return Center(
        child: AspectRatio(
          aspectRatio: videoController.value.aspectRatio,
          child: VideoPlayer(videoController),
        ),
      );
    }

    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) {
      return const SizedBox.shrink();
    }

    return Center(child: CameraPreview(controller));
  }

  Widget _buildTopBar() {
    return Positioned(
      top: 8,
      left: 8,
      right: 8,
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.close, color: Colors.white, size: 30),
            onPressed: () => Navigator.pop(context),
          ),
          const Spacer(),
          if (_result == null && _cameras.length > 1)
            IconButton(
              icon: const Icon(
                Icons.flip_camera_ios,
                color: Colors.white,
                size: 28,
              ),
              onPressed: _switchCamera,
            ),
        ],
      ),
    );
  }

  Widget _buildCaptureControls() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 34),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 150),
            child: _isRecording
                ? Text(
                    _formatDuration(_recordingSeconds),
                    key: const ValueKey('recording'),
                    style: const TextStyle(
                      color: Color(0xFFFF4D4F),
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  )
                : Text(
                    '轻触拍照，长按摄像'.tr,
                    key: const ValueKey('hint'),
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 14,
                    ),
                  ),
          ),
          const SizedBox(height: 16),
          GestureDetector(
            onTap: _takePhoto,
            onLongPressStart: (_) => _startVideoRecording(),
            onLongPressEnd: (_) => _stopVideoRecording(),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: _isRecording ? 86 : 76,
              height: _isRecording ? 86 : 76,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: _isRecording ? const Color(0xFFFF4D4F) : Colors.white,
                  width: 5,
                ),
              ),
              child: Center(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: _isRecording ? 40 : 58,
                  height: _isRecording ? 40 : 58,
                  decoration: BoxDecoration(
                    color: _isRecording
                        ? const Color(0xFFFF4D4F)
                        : Colors.white,
                    borderRadius: BorderRadius.circular(
                      _isRecording ? 10 : 999,
                    ),
                  ),
                  child: _isTakingPhoto
                      ? const Padding(
                          padding: EdgeInsets.all(14),
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPreviewControls() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 0, 28, 34),
      child: Row(
        children: [
          _RoundActionButton(icon: Icons.refresh, label: '重拍'.tr, onTap: _retake),
          const Spacer(),
          _RoundActionButton(
            icon: Icons.check,
            label: '发送'.tr,
            color: const Color(0xFF07C160),
            onTap: _send,
          ),
        ],
      ),
    );
  }

  String _formatDuration(int seconds) {
    final minutes = seconds ~/ 60;
    final remain = seconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${remain.toString().padLeft(2, '0')}';
  }
}

class _RoundActionButton extends StatelessWidget {
  const _RoundActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color = Colors.white,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final isPrimary = color != Colors.white;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: color,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 58,
              height: 58,
              child: Icon(
                icon,
                color: isPrimary ? Colors.white : Colors.black87,
                size: 30,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(label, style: const TextStyle(color: Colors.white, fontSize: 13)),
      ],
    );
  }
}
