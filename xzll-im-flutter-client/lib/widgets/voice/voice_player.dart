import 'package:flutter/foundation.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:just_audio/just_audio.dart';

/// 语音点按的决策（纯函数，便于单测钉微信语义）。
/// 同一消息正在播 → 暂停；同一消息已暂停 → 从当前位置续播；其它 → 停旧播新。
enum VoiceTapAction { pause, resume, stopAndPlay }

VoiceTapAction voiceTapAction({
  required bool isSameMsg,
  required bool isPlaying,
}) {
  if (!isSameMsg) return VoiceTapAction.stopAndPlay;
  return isPlaying ? VoiceTapAction.pause : VoiceTapAction.resume;
}

/// 语音播放器 - 管理语音消息的播放状态
/// 使用 just_audio 包进行真实音频播放
/// 单例模式：同时只能播放一段语音
class VoicePlayer {
  static final VoicePlayer _instance = VoicePlayer._internal();
  factory VoicePlayer() => _instance;
  VoicePlayer._internal() {
    // 构造即注册监听（曾放在 init() 里但从未有调用点 → completed 自动停止是死代码，
    // 语音自然播完也不复位、停不下来）。单例构造只跑一次，无需 _isInitialized 门控。
    _setupListeners();
  }

  /// just_audio 播放器实例
  final AudioPlayer _player = AudioPlayer();

  /// 当前活动的消息ID（正在播或暂停的都是它）
  final ValueNotifier<String?> _playingMsgId = ValueNotifier(null);
  ValueNotifier<String?> get playingMsgId => _playingMsgId;

  /// 是否真正在播放（vs 暂停）。暂停时 msgId 保留、playing=false，
  /// 界面据此把图标/波形还原为「可续播」而非永远"播放中"。
  final ValueNotifier<bool> _playing = ValueNotifier(false);
  ValueNotifier<bool> get playing => _playing;

  /// 播放进度 0.0 ~ 1.0
  final ValueNotifier<double> _progress = ValueNotifier(0.0);
  ValueNotifier<double> get progress => _progress;

  /// 播放状态回调
  VoidCallback? onPlayStateChanged;

  /// 播放进度回调
  void Function(Duration position, Duration total)? onPositionChanged;

  bool _disposed = false;

  void _setupListeners() {
    // 监听播放状态
    _player.playerStateStream.listen((state) {
      // 走查-取证：播放器状态全量打印（playing/processingState + player.error）
      debug('🎧 播放器状态: playing=${state.playing} '
          'processing=${state.processingState}');
      if (state.processingState == ProcessingState.completed) {
        // 播放完成，自动停止并重置 → 再点从头播（微信语义）
        _playingMsgId.value = null;
        _playing.value = false;
        _progress.value = 0.0;
        onPlayStateChanged?.call();
      }
    });

    // 监听播放进度
    _player.positionStream.listen((position) {
      final total = _player.duration;
      if (total != null && total.inMilliseconds > 0) {
        _progress.value = position.inMilliseconds / total.inMilliseconds;
        onPositionChanged?.call(position, total);
      }
    });
  }

  /// 播放语音消息
  /// [msgId] 消息ID
  /// [url] 语音文件URL或本地路径
  /// [duration] 预期时长（秒），仅作参考
  Future<void> play(String msgId, String url, {int duration = 0}) async {
    if (_disposed) return;

    switch (voiceTapAction(
      isSameMsg: _playingMsgId.value == msgId,
      isPlaying: _playing.value,
    )) {
      case VoiceTapAction.pause:
        await _player.pause();
        _playing.value = false;
        onPlayStateChanged?.call();
        return;
      case VoiceTapAction.resume:
        // 暂停态再点：从当前位置续播（just_audio 的 pause 保留 position，play 即续播）。
        // 曾错误地 seek(Duration.zero)，把续播变成了重播。
        await _player.play();
        _playing.value = true;
        onPlayStateChanged?.call();
        return;
      case VoiceTapAction.stopAndPlay:
        break; // fall through：停旧播新
    }

    // 停止之前的播放
    await stop();

    _playingMsgId.value = msgId;
    _progress.value = 0.0;

    try {
      // 走查-取证：播放前打印目标 URL/路径
      debug('🎧 播放请求: msgId=$msgId url=$url');
      // just_audio 支持本地文件路径和网络URL
      // 网络URL示例: https://example.com/voice.m4a
      // 本地文件示例: /tmp/voice_xxx.m4a 或 file:///tmp/voice_xxx.m4a
      await _player.setUrl(url);
      await _player.play();
      _playing.value = true;
      onPlayStateChanged?.call();
      debug('▶️ 开始播放语音: $msgId, url: $url');
    } catch (e, s) {
      debug('❌ 播放语音失败: $e');
      _playingMsgId.value = null;
      _playing.value = false;
      _progress.value = 0.0;
      onPlayStateChanged?.call();
    }
  }

  /// 停止播放
  Future<void> stop() async {
    if (_disposed) return;
    try {
      await _player.stop();
    } catch (_) {
      debug('停止语音播放失败');
    }
    _playingMsgId.value = null;
    _playing.value = false;
    _progress.value = 0.0;
  }

  /// 是否正在播放指定消息
  bool isPlaying(String msgId) {
    return _playingMsgId.value == msgId && _playing.value;
  }

  /// 是否处于暂停状态（活动消息但未在播）
  bool isPaused(String msgId) {
    return _playingMsgId.value == msgId && !_playing.value;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    stop();
    _player.dispose();
  }
}
