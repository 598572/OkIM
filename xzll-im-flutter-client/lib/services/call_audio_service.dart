import 'dart:math';
import 'dart:typed_data';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:just_audio/just_audio.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';

/// 通话音效管理服务
/// 优先使用 assets 中的自定义音效文件，不存在时使用程序生成的 DTMF 音调
class CallAudioService extends GetxService {
  static CallAudioService get to => Get.find();

  /// 来电震动实现（CH7W-034：振铃同时震动）。
  /// 测试注入点：widget/单测可替换记录调用（测试环境无 native HapticFeedback）。
  @visibleForTesting
  static Future<void> Function() vibrate = () => HapticFeedback.vibrate();

  late final AudioPlayer _ringPlayer;
  late final AudioPlayer _tonePlayer;

  bool _isRinging = false;
  bool _isPlayingRingback = false;

  @override
  void onInit() {
    super.onInit();
    _ringPlayer = AudioPlayer();
    _tonePlayer = AudioPlayer();
  }

  /// 播放来电振铃音（循环）+ 系统震动
  Future<void> startRingtone() async {
    if (_isRinging) return;
    _isRinging = true;
    try {
      await vibrate();
    } catch (e, s) {
      warning('[CallAudio] 来电震动失败: $e');
    }
    try {
      await _ringPlayer.setAsset('assets/audio/ringtone.mp3');
      await _ringPlayer.setLoopMode(LoopMode.all);
      await _ringPlayer.play();
    } catch (_) {
      debug('系统铃声播放失败，切换生成铃声');
      await _playGeneratedRingtone();
    }
  }

  /// 程序生成振铃音（双音调 440Hz + 480Hz）
  Future<void> _playGeneratedRingtone() async {
    try {
      final file = await _writeTempWav(
        _generateDualTone(440, 480, durationSeconds: 2),
      );
      await _ringPlayer.setFilePath(file.path);
      await _ringPlayer.setLoopMode(LoopMode.all);
      await _ringPlayer.play();
    } catch (e, s) {
      warning('[CallAudio] 生成振铃音失败: $e');
    }
  }

  /// 停止来电振铃音
  Future<void> stopRingtone() async {
    if (!_isRinging) return;
    _isRinging = false;
    try {
      await _ringPlayer.stop();
    } catch (e, s) {
      warning('[CallAudio] 停止振铃音失败: $e');
    }
  }

  /// 播放回铃音（呼叫方听到的嘟嘟声，循环）
  Future<void> startRingback() async {
    if (_isPlayingRingback) return;
    _isPlayingRingback = true;
    try {
      await _tonePlayer.setAsset('assets/audio/ringback.mp3');
      await _tonePlayer.setLoopMode(LoopMode.all);
      await _tonePlayer.play();
    } catch (_) {
      debug('系统回铃音播放失败，切换生成回铃音');
      await _playGeneratedRingback();
    }
  }

  /// 程序生成回铃音
  Future<void> _playGeneratedRingback() async {
    try {
      final file = await _writeTempWav(
        _generateToneBurst(
          440,
          onDurationMs: 1000,
          offDurationMs: 1000,
          cycles: 3,
        ),
      );
      await _tonePlayer.setFilePath(file.path);
      await _tonePlayer.setLoopMode(LoopMode.all);
      await _tonePlayer.play();
    } catch (e, s) {
      warning('[CallAudio] 生成回铃音失败: $e');
    }
  }

  /// 停止回铃音
  Future<void> stopRingback() async {
    if (!_isPlayingRingback) return;
    _isPlayingRingback = false;
    try {
      await _tonePlayer.stop();
    } catch (e, s) {
      warning('[CallAudio] 停止回铃音失败: $e');
    }
  }

  /// 播放通话结束提示音
  Future<void> playEndTone() async {
    try {
      await stopRingtone();
      await stopRingback();
      await _tonePlayer.setAsset('assets/audio/call_end.mp3');
      await _tonePlayer.setLoopMode(LoopMode.off);
      await _tonePlayer.play();
    } catch (_) {
      debug('提示音播放失败，尝试生成提示音');
      try {
        final file = await _writeTempWav(
          _generateToneBurst(
            480,
            onDurationMs: 250,
            offDurationMs: 100,
            cycles: 2,
          ),
        );
        await _tonePlayer.setFilePath(file.path);
        await _tonePlayer.setLoopMode(LoopMode.off);
        await _tonePlayer.play();
      } catch (e, s) {
        warning('[CallAudio] 播放结束音失败: $e');
      }
    }
  }

  /// 停止所有音效
  Future<void> stopAll() async {
    _isRinging = false;
    _isPlayingRingback = false;
    try {
      await _ringPlayer.stop();
      await _tonePlayer.stop();
    } catch (e, s) {
      warning('[CallAudio] 停止音效失败: $e');
    }
  }

  /// 将 WAV bytes 写入临时文件
  Future<File> _writeTempWav(Uint8List wavBytes) async {
    final tempDir = Directory.systemTemp;
    final file = File(
      '${tempDir.path}/call_tone_${DateTime.now().millisecondsSinceEpoch}.wav',
    );
    await file.writeAsBytes(wavBytes);
    return file;
  }

  /// 生成双音调 WAV 数据
  Uint8List _generateDualTone(int freq1, int freq2, {int durationSeconds = 2}) {
    final sampleRate = 8000;
    final numSamples = sampleRate * durationSeconds;
    final bytes = BytesBuilder();

    _writeWavHeader(bytes, numSamples * 2, sampleRate, 1, 16);

    for (var i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final sample = (sin(2 * pi * freq1 * t) + sin(2 * pi * freq2 * t)) / 2;
      final intValue = (sample * 16000).toInt();
      bytes.addByte(intValue & 0xFF);
      bytes.addByte((intValue >> 8) & 0xFF);
    }

    return bytes.toBytes();
  }

  /// 生成脉冲音调 WAV
  Uint8List _generateToneBurst(
    int freq, {
    int onDurationMs = 1000,
    int offDurationMs = 1000,
    int cycles = 3,
  }) {
    final sampleRate = 8000;
    final onSamples = (sampleRate * onDurationMs / 1000).toInt();
    final offSamples = (sampleRate * offDurationMs / 1000).toInt();
    final totalSamples = (onSamples + offSamples) * cycles;
    final bytes = BytesBuilder();

    _writeWavHeader(bytes, totalSamples * 2, sampleRate, 1, 16);

    for (var cycle = 0; cycle < cycles; cycle++) {
      for (var i = 0; i < onSamples; i++) {
        final t = i / sampleRate;
        final sample = sin(2 * pi * freq * t);
        final intValue = (sample * 16000).toInt();
        bytes.addByte(intValue & 0xFF);
        bytes.addByte((intValue >> 8) & 0xFF);
      }
      for (var i = 0; i < offSamples; i++) {
        bytes.addByte(0);
        bytes.addByte(0);
      }
    }

    return bytes.toBytes();
  }

  void _writeWavHeader(
    BytesBuilder bytes,
    int dataSize,
    int sampleRate,
    int channels,
    int bitsPerSample,
  ) {
    final byteRate = sampleRate * channels * bitsPerSample ~/ 8;
    final blockAlign = channels * bitsPerSample ~/ 8;

    bytes.add([0x52, 0x49, 0x46, 0x46]); // RIFF
    _writeInt32(bytes, 36 + dataSize);
    bytes.add([0x57, 0x41, 0x56, 0x45]); // WAVE
    bytes.add([0x66, 0x6D, 0x74, 0x20]); // fmt
    _writeInt32(bytes, 16);
    _writeInt16(bytes, 1); // PCM
    _writeInt16(bytes, channels);
    _writeInt32(bytes, sampleRate);
    _writeInt32(bytes, byteRate);
    _writeInt16(bytes, blockAlign);
    _writeInt16(bytes, bitsPerSample);
    bytes.add([0x64, 0x61, 0x74, 0x61]); // data
    _writeInt32(bytes, dataSize);
  }

  void _writeInt32(BytesBuilder bytes, int value) {
    bytes.addByte(value & 0xFF);
    bytes.addByte((value >> 8) & 0xFF);
    bytes.addByte((value >> 16) & 0xFF);
    bytes.addByte((value >> 24) & 0xFF);
  }

  void _writeInt16(BytesBuilder bytes, int value) {
    bytes.addByte(value & 0xFF);
    bytes.addByte((value >> 8) & 0xFF);
  }

  @override
  void onClose() {
    _ringPlayer.dispose();
    _tonePlayer.dispose();
    super.onClose();
  }
}
