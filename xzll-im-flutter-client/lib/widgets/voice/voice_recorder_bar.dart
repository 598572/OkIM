import 'dart:async';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:get/get.dart';

/// 语音录制栏 - 微信风格"按住说话"
/// 使用 record 包进行真实录音，支持按下录音、松开发送、上滑取消
class VoiceRecorderBar extends StatefulWidget {
  final Function(String filePath, int duration) onVoiceRecorded;

  const VoiceRecorderBar({super.key, required this.onVoiceRecorded});

  @override
  State<VoiceRecorderBar> createState() => _VoiceRecorderBarState();
}

class _VoiceRecorderBarState extends State<VoiceRecorderBar>
    with TickerProviderStateMixin {
  final AudioRecorder _recorder = AudioRecorder();

  bool _isRecording = false;
  bool _isCanceled = false;
  String? _currentRecordingPath;

  // 录音浮层（CH7W-041）：OverlayEntry 顶层定位，不参与输入栏 Column 布局，
  // 修复「按住说话时输入栏被浮层顶开跳动」。
  OverlayEntry? _recordingOverlay;

  // 录音动画相关
  late AnimationController _pulseController;
  Timer? _durationTimer;
  int _recordDuration = 0;

  // 最大录音时长（秒）
  static const int _maxDuration = 60;

  /// 录音浮层挂在 root overlay：黑底波纹+秒数，屏幕中央偏上
  void _showRecordingOverlay() {
    final overlay = Overlay.of(context, rootOverlay: true);
    _recordingOverlay?.remove();
    _recordingOverlay = OverlayEntry(
      builder: (ctx) => Positioned(
        top: MediaQuery.of(ctx).size.height * 0.32,
        left: 0,
        right: 0,
        child: Center(child: _buildRecordingPanel()),
      ),
    );
    overlay.insert(_recordingOverlay!);
  }

  void _hideRecordingOverlay() {
    _recordingOverlay?.remove();
    _recordingOverlay = null;
  }

  /// 录音状态变化（秒数/取消态）→ 浮层内容需要重建
  void _refreshRecordingOverlay() {
    _recordingOverlay?.markNeedsBuild();
  }

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    );
  }

  @override
  void dispose() {
    _hideRecordingOverlay();
    _pulseController.dispose();
    _durationTimer?.cancel();
    _recorder.dispose();
    super.dispose();
  }

  Future<bool> _requestPermission() async {
    // Android: 录音权限
    // iOS: Info.plist 需要添加 NSMicrophoneUsageDescription
    final status = await Permission.microphone.request();
    if (!status.isGranted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('需要麦克风权限才能录音'.tr),
            duration: Duration(seconds: 2),
          ),
        );
      }
      return false;
    }
    return true;
  }

  Future<void> _startRecording() async {
    // 检查麦克风权限
    final hasPermission = await _requestPermission();
    if (!hasPermission) return;

    // 检查设备是否支持录音
    if (!await _recorder.hasPermission()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('无法获取麦克风权限'.tr),
            duration: Duration(seconds: 2),
          ),
        );
      }
      return;
    }

    // 生成录音文件路径
    final tempDir = await getTemporaryDirectory();
    _currentRecordingPath =
        '${tempDir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';

    try {
      // 开始录音 - AAC格式（m4a容器）
      // Android: 需要确保 AndroidManifest.xml 无 RECORD_AUDIO 冲突配置
      // iOS: 需要确保 Info.plist 包含 NSMicrophoneUsageDescription
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          numChannels: 1,
          sampleRate: 44100,
        ),
        path: _currentRecordingPath!,
      );

      // 权限/启动链路是异步的，期间可能已离开页面：mounted 守卫防
      // setState/Overlay 插入打在已 dispose 的 State 上
      if (!mounted) return;
      setState(() {
        _isRecording = true;
        _isCanceled = false;
        _recordDuration = 0;
      });
      _pulseController.repeat();
      _showRecordingOverlay();

      // 计时器，每秒+1
      _durationTimer?.cancel();
      _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        _recordDuration++;
        if (mounted) setState(() {});
        _refreshRecordingOverlay();
        // 最大录音时长自动发送
        if (_recordDuration >= _maxDuration) {
          _stopRecording(false);
        }
      });
    } catch (e, s) {
      debug('录音启动失败: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('录音启动失败: @e'.trParams({'e': '$e'})),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<void> _stopRecording(bool cancel) async {
    if (!_isRecording) return;

    _pulseController.stop();
    _durationTimer?.cancel();

    final path = _currentRecordingPath;
    final duration = _recordDuration;

    setState(() {
      _isRecording = false;
      _isCanceled = false;
    });
    _hideRecordingOverlay();

    if (cancel) {
      // 取消录音，停止并丢弃
      try {
        await _recorder.stop();
      } catch (_) {
        debug('停止录音失败（已取消）');
      }
      debug('录音已取消');
      return;
    }

    // 停止录音并获取文件路径
    try {
      final recordedPath = await _recorder.stop();

      if (duration < 1) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('说话时间太短'.tr),
              duration: Duration(seconds: 1),
            ),
          );
        }
        return;
      }

      if (recordedPath != null && recordedPath.isNotEmpty) {
        debug('录音完成: $recordedPath, 时长: ${duration}s');
        widget.onVoiceRecorded(recordedPath, duration);
      } else {
        debug('录音失败：未获取到文件路径');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('录音失败，请重试'.tr),
              duration: Duration(seconds: 1),
            ),
          );
        }
      }
    } catch (e, s) {
      debug('停止录音失败: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('录音失败: @e'.trParams({'e': '$e'})),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 按住说话按钮（录音浮层走 OverlayEntry 顶层定位，不参与本布局——
        // CH7W-041：修复录音时输入栏被浮层顶开跳动）
        GestureDetector(
          onLongPressStart: (_) => _startRecording(),
          onLongPressMoveUpdate: (details) {
            // 上滑超过80dp则判定为取消
            final box = context.findRenderObject() as RenderBox;
            final localY = box.globalToLocal(details.globalPosition).dy;
            setState(() {
              _isCanceled = localY < -80;
            });
            _refreshRecordingOverlay();
          },
          onLongPressEnd: (_) => _stopRecording(_isCanceled),
          child: Container(
            width: double.infinity,
            height: 48,
            decoration: BoxDecoration(
              color: _isRecording
                  ? (_isCanceled ? Colors.red[100] : Colors.grey[300])
                  : Colors.grey[200],
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: Text(
              _isRecording
                  ? (_isCanceled ? '松开手指，取消发送' : '手指上滑，取消发送')
                  : '按住 说话',
              style: TextStyle(
                fontSize: 16,
                color: _isRecording
                    ? (_isCanceled ? Colors.red : Colors.black87)
                    : Colors.black54,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 录音中的浮层面板（黑底波纹 + 秒数，OverlayEntry 顶层渲染）
  Widget _buildRecordingPanel() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      decoration: BoxDecoration(
        color: Colors.black87,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 波纹动画
          AnimatedBuilder(
            animation: _pulseController,
            builder: (context, child) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(5, (index) {
                  final phase = _pulseController.value * 2 * pi + index * 0.8;
                  final height = 8.0 + 16.0 * (0.5 + 0.5 * sin(phase));
                  return Container(
                    width: 4,
                    height: height,
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      color: _isCanceled ? Colors.red : Colors.white,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  );
                }),
              );
            },
          ),
          const SizedBox(height: 8),
          // 走查9轮：最后 5 秒红字预警「即将自动发送」（微信语义）
          Text(
            _isCanceled
                ? '松开手指，取消发送'
                : (_recordDuration >= _maxDuration - 5
                      ? '$_recordDuration" 即将自动发送'
                      : '$_recordDuration"'),
            style: TextStyle(
              color: _isCanceled
                  ? Colors.white
                  : (_recordDuration >= _maxDuration - 5
                        ? Colors.redAccent
                        : Colors.white),
              fontSize: 14,
              fontWeight: _recordDuration >= _maxDuration - 5
                  ? FontWeight.bold
                  : FontWeight.normal,
            ),
          ),
        ],
      ),
    );
  }
}
